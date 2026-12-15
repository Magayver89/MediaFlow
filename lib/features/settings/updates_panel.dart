import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database_startup.dart';
import '../../core/desktop_session.dart';
import '../../core/windows_path.dart';
import '../../core/technical_services.dart';
import '../../domain/execution/execution.dart';
import '../../domain/infrastructure/technical_log.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/execution/execution_pipeline.dart';
import '../../services/infrastructure/managed_engine_updates.dart';
import '../../services/infrastructure/application_updates.dart';
import '../../services/infrastructure/application_update_journal.dart';
import '../../services/infrastructure/official_releases.dart';
import '../../services/process/process_runner.dart';
import '../../services/process/windows_process_runner.dart';
import '../downloads/execution_controller.dart';

final releaseSourceProvider = Provider<ReleaseSource>(
  (ref) => const OfficialReleases(),
);
final _updater = Provider(
  (ref) => ManagedEngineUpdates(
    ref.watch(infrastructureSettingsProvider),
    ref.watch(managedUpdateStoreProvider),
    ref.watch(releaseSourceProvider),
    WindowsProcessRunner(),
    EngineManager(
      ref.watch(desktopProcessRunnerProvider),
      const WindowsEngineFiles(),
    ),
  ),
);
final _applicationUpdater = Provider(
  (ref) => ApplicationUpdates(
    ref.watch(infrastructureSettingsProvider).location,
    ref.watch(releaseSourceProvider),
    WindowsProcessRunner(),
  ),
);
final _applicationSelection = FutureProvider.autoDispose(
  (ref) => ref.watch(_applicationUpdater).journal.read(),
  retry: (_, _) => null,
);

final buildInformationProvider = FutureProvider((ref) async {
  const platform = MethodChannel('mediaflow/windows_paths');
  return platform.invokeMapMethod<String, String>('buildInformation');
}, retry: (_, _) => null);

class UpdatesPanel extends StatelessWidget {
  const UpdatesPanel({super.key});

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Atualizações', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 12),
      Card.outlined(
        margin: EdgeInsets.zero,
        child: Column(
          children: [
            for (final component in UpdateComponent.values)
              _ComponentTile(component),
          ],
        ),
      ),
    ],
  );
}

class _ComponentTile extends ConsumerStatefulWidget {
  const _ComponentTile(this.component);
  final UpdateComponent component;
  @override
  ConsumerState<_ComponentTile> createState() => _ComponentTileState();
}

class _ComponentTileState extends ConsumerState<_ComponentTile> {
  ProcessCancellation? _operation;
  OfficialRelease? _candidate;
  String? _status;
  List<EngineStatus>? _installed;
  bool _rollback = false;
  bool _restoreOriginal = false;
  bool _newer = false;
  bool _waitingForClose = false;
  double? _progress;

  @override
  void dispose() {
    _operation?.cancel();
    super.dispose();
  }

  Future<void> _perform(
    LogOperation type,
    Future<String> Function(ProcessCancellation) action,
  ) async {
    if (_operation != null) return;
    final operation = ProcessCancellation();
    final events = ref.read(technicalLogProvider);
    final clock = Stopwatch()..start();
    setState(() {
      _operation = operation;
      _progress = null;
      _status = null;
    });
    var outcome = LogOutcome.succeeded;
    try {
      _status = await action(operation);
    } on UpdateFailure catch (error) {
      _status = error.problem.label;
      outcome = switch (error.problem) {
        UpdateProblem.cancelled => LogOutcome.cancelled,
        UpdateProblem.integrity ||
        UpdateProblem.signature => LogOutcome.integrity,
        UpdateProblem.network => LogOutcome.network,
        UpdateProblem.pending => LogOutcome.uncertainty,
        _ => LogOutcome.failed,
      };
    } on ExecutionFailure catch (error) {
      _status = error.issue == ExecutionIssue.busy
          ? 'Há uma operação ativa no perfil do MediaFlow.'
          : error.issue.label;
      outcome = error.issue == ExecutionIssue.busy
          ? LogOutcome.busy
          : LogOutcome.failed;
    } catch (_) {
      _status = 'Não foi possível concluir a operação de atualização.';
      outcome = LogOutcome.failed;
    } finally {
      try {
        await events.append([
          (
            recordedAt: DateTime.now(),
            level: outcome == LogOutcome.succeeded
                ? LogLevel.info
                : LogLevel.warn,
            component: LogComponent.updates,
            operation: type,
            outcome: outcome,
            durationMs: clock.elapsedMilliseconds,
            exitCode: null,
            queueEvent: null,
          ),
        ]);
      } catch (_) {
        // O estado da atualização está na tabela de intenções.
      }
      if (mounted) {
        if (widget.component == UpdateComponent.mediaFlow) {
          ref.invalidate(_applicationSelection);
        }
        setState(() => _operation = null);
      }
    }
  }

  Future<void> _check() => _perform(LogOperation.lookup, (signal) async {
    final update = ref.read(_updater);
    final controller = ref.read(executionControllerProvider.notifier);
    final component = widget.component;
    _candidate = null;
    _newer = false;
    if (component.engines.isNotEmpty) {
      final selected = await update.store.selection(component);
      _rollback = selected.previous != null;
      _restoreOriginal =
          selected.active != null &&
          await update.store.original(component) != null;
    } else {
      final app = await ref.read(_applicationUpdater).journal.read();
      _rollback = app?.previous != null;
      _waitingForClose = app?.phase == ApplicationUpdatePhase.waiting;
    }
    final release = _candidate = await controller.prepareDispatch(() async {
      if (component.engines.isNotEmpty) {
        _installed = await update.inspect(component, signal);
      }
      return update.source.latest(component, signal);
    });
    if (release == null) {
      if (_waitingForClose) {
        return 'Pacote preparado. Feche o MediaFlow para concluir a troca na próxima abertura.';
      }
      return component == UpdateComponent.mediaFlow
          ? 'Nenhuma atualização oficial disponível.'
          : 'Nenhuma versão estável verificável disponível.';
    }
    if (component == UpdateComponent.mediaFlow) {
      final app = ref.read(_applicationUpdater);
      _rollback = (await app.journal.read())?.previous != null;
      final installed = (await ref.read(
        buildInformationProvider.future,
      ))?['version'];
      _newer =
          release.asset != null &&
          installed != null &&
          (compareStableVersions(release.version, installed.split('+').first) ??
                  0) >
              0;
      return _newer
          ? 'Atualização oficial do aplicativo disponível.'
          : 'Nenhuma atualização oficial disponível.';
    }
    _newer = _installed!.every(
      (motor) =>
          motor.version == null ||
          (compareStableVersions(release.version, motor.version!) ?? 0) > 0,
    );
    return _newer
        ? 'Atualização estável disponível para Windows x64.'
        : 'A versão oficial não é mais recente que as versões instaladas.';
  });

  Future<void> _change({
    OfficialRelease? candidate,
    bool original = false,
  }) async {
    final title = original
        ? 'Restaurar a configuração manual original?'
        : candidate == null
        ? 'Restaurar a versão anterior?'
        : 'Ativar a versão ${candidate.version}?';
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: const Text(
          'A operação verifica o conjunto antes de alterar a seleção dos motores. Os caminhos configurados manualmente são preservados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Autorizar'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    await _perform(
      candidate == null ? LogOperation.rollback : LogOperation.activate,
      (signal) async {
        final update = ref.read(_updater);
        final execution = ref.read(executionServiceProvider);
        if (execution is! ExecutionPipeline) {
          throw const UpdateFailure(UpdateProblem.unavailable);
        }
        await execution.prepareDispatch(() async {
          if (widget.component == UpdateComponent.mediaFlow) {
            final app = ref.read(_applicationUpdater);
            if (candidate == null) {
              await app.requestRollbackWhileHeld();
            } else {
              final version = (await ref.read(
                buildInformationProvider.future,
              ))?['version'];
              if (version == null) {
                throw const UpdateFailure(UpdateProblem.incompatible);
              }
              await app.prepareWhileHeld(
                candidate,
                version,
                signal,
                (done, total) {
                  if (mounted) setState(() => _progress = done / total);
                },
                installedExecutable: WindowsPath.parse(
                  Platform.resolvedExecutable,
                  localOnly: true,
                ),
              );
            }
            _waitingForClose = true;
          } else if (original) {
            await update.restoreOriginalWhileHeld(widget.component, signal);
          } else if (candidate == null) {
            await update.rollbackWhileHeld(widget.component, signal);
          } else {
            await update.installWhileHeld(candidate, signal, (done, total) {
              if (mounted) setState(() => _progress = done / total);
            });
          }
        });
        if (_waitingForClose) {
          return 'Pacote preparado. Feche o MediaFlow para verificar e concluir a troca na próxima abertura.';
        }
        _candidate = null;
        _newer = false;
        final selected = await update.store.selection(widget.component);
        _rollback = selected.previous != null;
        _restoreOriginal =
            selected.active != null &&
            await update.store.original(widget.component) != null;
        _installed = await update.inspect(
          widget.component,
          ProcessCancellation(),
        );
        return original
            ? 'Configuração original verificada e restaurada.'
            : candidate == null
            ? 'Versão anterior verificada e restaurada.'
            : 'Versão verificada e ativada.';
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final checked = _candidate;
    final runningQueue = ref.watch(
      executionControllerProvider.select((value) => value.active),
    );
    final available = !runningQueue && _operation == null;
    final info = widget.component == UpdateComponent.mediaFlow
        ? ref.watch(buildInformationProvider).value
        : null;
    final app = widget.component == UpdateComponent.mediaFlow
        ? ref.watch(_applicationSelection).value
        : null;
    return ExpansionTile(
      title: Text(widget.component.label),
      subtitle: Text(widget.component.repository),
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (info?['version'] case final version?)
                Text(
                  'Versão instalada $version · Windows ${info?['architecture'] ?? ''}',
                ),
              if (app != null && app.phase != ApplicationUpdatePhase.idle)
                Text(app.phase.label(rollback: app.rollback)),
              for (final engine in _installed ?? const <EngineStatus>[])
                Text(
                  '${engine.kind.label} · ${engine.version ?? engine.state.description}',
                ),
              if (checked case final release?) ...[
                Text(
                  'Versão oficial ${release.version} · publicada em ${MaterialLocalizations.of(context).formatCompactDate(release.publishedAt.toLocal())}',
                ),
                if (release.sha256 case final hash?)
                  SelectableText('SHA-256 $hash'),
              ],
              if (_operation != null)
                LinearProgressIndicator(
                  value: _progress == 1 ? null : _progress,
                ),
              if (_status case final message?)
                Semantics(liveRegion: true, child: Text(message)),
              if (runningQueue)
                const Text(
                  'Atualizações suspensas enquanto a fila está ativa.',
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: available ? _check : null,
                    child: const Text('Consultar versão oficial'),
                  ),
                  if (_newer && checked != null)
                    FilledButton(
                      onPressed: available
                          ? () => _change(candidate: checked)
                          : null,
                      child: const Text('Verificar e ativar'),
                    ),
                  if (_rollback || app?.previous != null)
                    OutlinedButton(
                      onPressed: available ? () => _change() : null,
                      child: const Text('Restaurar versão anterior'),
                    ),
                  if (_restoreOriginal)
                    OutlinedButton(
                      onPressed: available
                          ? () => _change(original: true)
                          : null,
                      child: const Text('Restaurar configuração original'),
                    ),
                  if (_waitingForClose ||
                      app?.phase == ApplicationUpdatePhase.waiting)
                    FilledButton(
                      onPressed: _operation == null
                          ? () => DesktopSession.requestExit(context)
                          : null,
                      child: const Text('Fechar para concluir a atualização'),
                    ),
                  if (_operation case final running?)
                    TextButton(
                      onPressed: running.cancel,
                      child: const Text('Cancelar'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
