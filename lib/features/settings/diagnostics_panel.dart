import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../data/sqlite/media_database.dart';
import '../../core/database_startup.dart';
import '../../core/technical_services.dart';
import '../../core/windows_path.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/execution/windows_publication.dart';
import '../../services/infrastructure/infrastructure_diagnostics.dart';
import '../../services/infrastructure/windows_storage_probe.dart';
import '../../services/process/process_runner.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../domain/execution/execution.dart';
import '../../domain/infrastructure/technical_log.dart';
import '../../services/infrastructure/official_releases.dart';
import '../../services/infrastructure/sanitized_diagnostic.dart';
import '../../services/infrastructure/application_update_journal.dart';
import '../catalog/catalog_providers.dart';
import '../downloads/execution_controller.dart';
import 'updates_panel.dart';

final infrastructureDiagnosticsProvider = Provider<InfrastructureDiagnostics>(
  (ref) => LocalInfrastructureDiagnostics(
    ref.watch(infrastructureSettingsProvider),
    EngineManager(
      ref.watch(desktopProcessRunnerProvider),
      const WindowsEngineFiles(),
    ),
    const WindowsStorageProbe(),
  ),
);

const _pathPicker = MethodChannel('mediaflow/windows_paths');

class DiagnosticsPanel extends ConsumerStatefulWidget {
  const DiagnosticsPanel({this.onReport, super.key});

  final ValueChanged<InfrastructureReport>? onReport;

  @override
  ConsumerState<DiagnosticsPanel> createState() => DiagnosticsPanelState();
}

class DiagnosticsPanelState extends ConsumerState<DiagnosticsPanel> {
  InfrastructureReport? _report;
  List<String> _summary = [];
  String? _error;
  bool _exporting = false;
  ProcessCancellation? _running;
  bool _choosingDestination = false;

  Future<void> verifyEnvironment() async {
    if (_running == null && !_choosingDestination) await _execute();
  }

  Future<void> chooseDestination() async {
    if (_running != null || _choosingDestination) return;
    setState(() => _choosingDestination = true);
    try {
      final selected = await _pathPicker.invokeMethod<String>('pickDirectory');
      if (selected == null || !mounted) return;
      final destination = WindowsPath.parse(selected, localOnly: true);
      final database = ref.read(infrastructureSettingsProvider).location;
      await withPinnedUpdateDirectory(destination, (_) async {
        final installed = await File(
          Platform.resolvedExecutable,
        ).resolveSymbolicLinks();
        final output = await Directory(
          destination.value,
        ).resolveSymbolicLinks();
        final application = p.windows.dirname(installed).toLowerCase();
        final path = output.toLowerCase();
        final profile = await Directory(
          p.windows.dirname(p.windows.dirname(database)),
        ).resolveSymbolicLinks();
        for (final protected in [application, profile.toLowerCase()]) {
          if (p.windows.equals(protected, path) ||
              p.windows.isWithin(protected, path) ||
              p.windows.isWithin(path, protected)) {
            throw const FormatException('Pasta de instalação ou perfil');
          }
        }
        final storage = await const WindowsStorageProbe().inspect(destination);
        if (storage.state != StorageState.writable ||
            (storage.availableBytes ?? 0) <= 0) {
          throw const FormatException('Destino sem espaço ou permissão');
        }
        if (!mounted) return;
        await ref
            .read(infrastructureDiagnosticsProvider)
            .configure(InfrastructurePath.destination, destination.value);
      });
      if (!mounted) return;
      ref.invalidate(defaultCatalogDestinationProvider);
      _report = null;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Pasta de destino salva.')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Escolha uma pasta existente em NTFS, com espaço e permissão de gravação, fora da instalação e do perfil.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _choosingDestination = false);
    }
  }

  @override
  void dispose() {
    _running?.cancel();
    super.dispose();
  }

  Future<void> _export(InfrastructureReport report) async {
    setState(() => _exporting = true);
    final settings = ref.read(infrastructureSettingsProvider);
    final logs = ref.read(technicalLogProvider);
    final active = ref.read(executionControllerProvider).active;
    final build = ref.read(buildInformationProvider.future);
    final access = ref.read(youtubeAccessProvider);
    try {
      final target = await _pathPicker.invokeMethod<String>(
        'saveDiagnosticText',
      );
      if (target == null || !mounted) return;
      final queue = SqliteAuthorizedQueue(settings.location);
      final uncertain = await _publicationUncertain(queue);
      final detail = await build.catchError((Object _) => null);
      final entries = await logs.page(limit: 3000);
      final text = renderSanitizedDiagnostic(
        report,
        entries,
        queueActive: active,
        publicationUncertain: uncertain,
        appVersion: detail?['version'],
        accessMode: (await access?.repository.load())?.mode,
        limits: await settings.loadQueueLimits(),
        providerDeadline: await queue.providerBlockedUntil(),
        updatePhase: (await ApplicationUpdateJournal(
          settings.location,
        ).read())?.phase,
      );
      await writeSanitizedDiagnostic(target, text);
      if (mounted) setState(() => _error = 'Diagnóstico sanitizado salvo.');
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Não foi possível salvar o diagnóstico sanitizado em um arquivo novo.',
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<bool> _publicationUncertain(SqliteAuthorizedQueue queue) async {
    try {
      await queue.assertPublicationsSettled();
      return false;
    } on ExecutionFailure catch (error) {
      if (error.issue != ExecutionIssue.uncertain) rethrow;
      return true;
    }
  }

  Future<void> _execute({
    Future<bool> Function(InfrastructureDiagnostics)? configure,
  }) async {
    if (_running != null) return;
    final cancellation = ProcessCancellation();
    setState(() {
      _running = cancellation;
      _error = null;
    });
    try {
      final service = ref.read(infrastructureDiagnosticsProvider);
      if (configure != null && !await configure(service)) return;
      final result = await service.inspect(cancellation: cancellation);
      if (!mounted) return;
      setState(() => _report = result);
      widget.onReport?.call(result);
      if (service is LocalInfrastructureDiagnostics &&
          result.database.problem == null) {
        final summary = await _inspectProfile();
        if (mounted) setState(() => _summary = summary);
      }
      if (mounted && service is LocalInfrastructureDiagnostics) {
        try {
          await ref.read(technicalLogProvider).append([
            (
              recordedAt: DateTime.now(),
              level: result.ready ? LogLevel.info : LogLevel.warn,
              component: LogComponent.application,
              operation: LogOperation.diagnostics,
              outcome: result.ready ? LogOutcome.succeeded : LogOutcome.failed,
              durationMs: null,
              exitCode: null,
              queueEvent: null,
            ),
          ]);
        } catch (_) {
          // O relatório local fica disponível mesmo se o log não puder ser gravado.
        }
      }
    } on FormatException {
      if (mounted) {
        setState(
          () => _error =
              'O caminho selecionado não é válido para esta configuração.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível concluir o diagnóstico.');
      }
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  Future<List<String>> _inspectProfile() async {
    final settings = ref.read(infrastructureSettingsProvider);
    final queue = SqliteAuthorizedQueue(settings.location);
    final controller = ref.read(executionControllerProvider);
    final access = ref.read(youtubeAccessProvider);
    final updates = ref.read(managedUpdateStoreProvider);
    final installed = ref.read(buildInformationProvider.future);
    final limits = await settings.loadQueueLimits();
    final encoder = await settings.loadConversion();
    final batch = await queue.overview(id: controller.batchId);
    final deadline = await queue.providerBlockedUntil();
    final configured = await access?.repository.load();
    final activeEncoder = controller.progressByJob.values
        .map((progress) => progress.conversion?.encoder)
        .nonNulls
        .toSet();
    final managed = <String>[];
    for (final component in UpdateComponent.values.where(
      (component) => component.engines.isNotEmpty,
    )) {
      if ((await updates.selection(component)).active != null) {
        managed.add(component.label);
      }
    }
    var uncertainty = 'Nenhuma publicação pendente de reconciliação.';
    try {
      await queue.assertPublicationsSettled();
    } on ExecutionFailure catch (error) {
      if (error.issue != ExecutionIssue.uncertain) rethrow;
      uncertainty = error.issue.label;
    }
    final buildInfo = await installed.catchError((Object _) => null);
    return [
      if (buildInfo?['version'] case final version?)
        'MediaFlow $version · Windows ${buildInfo?['architecture'] ?? ''}',
      controller.active
          ? 'Fila em execução.'
          : 'Fila sem execução ativa nesta janela.',
      '${limits.downloads} downloads e ${limits.processing} conversões configurados.',
      if (batch != null)
        'Lote ${batch.id} · ${batch.effective.downloads} downloads e ${batch.effective.processing} conversões efetivos.',
      'Encoder configurado · ${encoder.encoder.label}',
      if (activeEncoder.isNotEmpty)
        'Encoders em uso · ${activeEncoder.join(', ')}',
      if (configured != null) 'Acesso · ${configured.mode.label}',
      if (deadline != null)
        'Provedor suspenso até ${deadline.toLocal().toIso8601String()}.',
      uncertainty,
      if (managed.isNotEmpty) 'Motores gerenciados · ${managed.join(', ')}',
    ];
  }

  Future<void> _pick(InfrastructurePath key, {bool clear = false}) => _execute(
    configure: (service) async {
      final folder =
          key == InfrastructurePath.destination ||
          key == InfrastructurePath.engineDirectory;
      final path = clear
          ? null
          : await _pathPicker.invokeMethod<String>(
              folder ? 'pickDirectory' : 'pickExecutable',
            );
      if (!mounted || (!clear && path == null)) return false;
      if (!clear && key == InfrastructurePath.engineDirectory) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Confiar nesta pasta de motores?'),
            content: const Text(
              'O diagnóstico executará os motores encontrados nesta pasta para consultar suas versões. Selecione apenas uma pasta sob seu controle, com componentes de fontes oficiais.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Confiar e salvar'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return false;
      }
      await service.configure(key, path);
      if (mounted && key == InfrastructurePath.destination) {
        ref.invalidate(defaultCatalogDestinationProvider);
      }
      return true;
    },
  );

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final enabled = _running == null && !_choosingDestination;
    final configured = report?.settings?.paths ?? const {};
    final status = report?.database;
    final storage = report?.storage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          headingLevel: 2,
          child: Text(
            'Diagnóstico do sistema',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 12),
        Card.outlined(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (report != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      report.ready
                          ? 'Ambiente disponível'
                          : 'Ambiente requer atenção',
                    ),
                  ),
                if (_error != null)
                  Semantics(liveRegion: true, child: Text(_error!)),
                if (!enabled)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Executando diagnóstico',
                  ),
                const SizedBox(height: 8),
                FilledButton.tonal(
                  onPressed: enabled ? _execute : null,
                  child: Text(
                    report == null
                        ? 'Executar diagnóstico'
                        : 'Executar novamente',
                  ),
                ),
                if (report != null)
                  OutlinedButton(
                    onPressed: enabled && !_exporting
                        ? () => _export(report)
                        : null,
                    child: const Text('Exportar diagnóstico sanitizado'),
                  ),
                if (status != null) ...[
                  const Divider(),
                  Text(
                    'SQLite',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(switch (status.problem) {
                    null => 'Disponível',
                    DatabaseProblem.corrupt => 'Banco corrompido',
                    DatabaseProblem.busy => 'Banco ocupado',
                    DatabaseProblem.incompatible => 'Banco incompatível',
                    DatabaseProblem.unavailable => 'Banco indisponível',
                  }),
                  SelectableText(status.path),
                  if (status.schemaVersion != null)
                    Text(
                      'SQLite ${status.sqliteVersion} · Migração ${status.schemaVersion}',
                    ),
                ],
                if (_summary.isNotEmpty) ...[
                  const Divider(),
                  for (final line in _summary) Text(line),
                ],
                const Divider(),
                _pathRow(
                  'Destino',
                  InfrastructurePath.destination,
                  configured[InfrastructurePath.destination]?.value,
                  enabled,
                ),
                if (storage != null) ...[
                  Text(switch (storage.state) {
                    StorageState.notConfigured =>
                      'Gravação ainda não verificada',
                    StorageState.writable => 'Gravação permitida',
                    StorageState.missing => 'Destino ausente',
                    StorageState.denied => 'Gravação sem permissão',
                    StorageState.unavailable => 'Gravação indisponível',
                  }),
                  Text(
                    storage.availableBytes == null
                        ? 'Espaço disponível desconhecido'
                        : 'Espaço disponível: ${(storage.availableBytes! / (1024 * 1024)).toStringAsFixed(1)} MiB',
                  ),
                ],
                const Divider(),
                _pathRow(
                  'Pasta confiável de motores',
                  InfrastructurePath.engineDirectory,
                  configured[InfrastructurePath.engineDirectory]?.value,
                  enabled,
                ),
                for (final kind in EngineKind.values) ...[
                  const SizedBox(height: 12),
                  _engineRow(
                    kind,
                    report?.engines
                        .where((engine) => engine.kind == kind)
                        .firstOrNull,
                    enabled,
                    configured[InfrastructurePath.values.byName(kind.name)]
                        ?.value,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _pathRow(
    String label,
    InfrastructurePath key,
    String? path,
    bool enabled, {
    String? candidate,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      if ((path ?? candidate) != null) SelectableText((path ?? candidate)!),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
            onPressed: enabled ? () => _pick(key) : null,
            child: Text('Selecionar $label'),
          ),
          if (path != null)
            TextButton(
              onPressed: enabled ? () => _pick(key, clear: true) : null,
              child: Text('Limpar $label'),
            ),
        ],
      ),
    ],
  );

  Widget _engineRow(
    EngineKind kind,
    EngineStatus? status,
    bool enabled,
    String? manual,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _pathRow(
          kind.label,
          InfrastructurePath.values.byName(kind.name),
          manual,
          enabled,
          candidate: status?.path,
        ),
        Text(engineDiagnosticLabel(status)),
      ],
    );
  }
}

String engineDiagnosticLabel(EngineStatus? status) => switch (status?.state) {
  null => 'Aguardando diagnóstico',
  EngineState.available => 'Disponível · ${status!.version!}',
  EngineState.missing => 'Componente ausente',
  EngineState.invalid => 'Executável inválido',
  EngineState.incompatible => 'Componente incompatível',
  EngineState.permissionDenied => 'Permissão negada',
  EngineState.timedOut => 'Tempo limite excedido',
  EngineState.executionError => 'Erro de execução',
  EngineState.cancelled => 'Diagnóstico cancelado',
};
