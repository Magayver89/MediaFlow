import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/technical_services.dart';
import '../../domain/catalog/youtube_link.dart';
import '../../domain/execution/execution.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../../domain/infrastructure/technical_log.dart';
import '../../services/catalog/youtube_metadata_service.dart';
import '../../services/execution/execution_pipeline.dart';
import '../../services/process/process_runner.dart';
import '../catalog/catalog_providers.dart';
import '../downloads/execution_controller.dart';

const _picker = MethodChannel('mediaflow/windows_paths');

final _accessState = FutureProvider((ref) async {
  final access = ref.watch(youtubeAccessProvider);
  if (access == null) return null;
  final configuration = await access.repository.load();
  return (mode: configuration.mode, firefox: await access.firefoxAvailable);
}, retry: (_, _) => null);

class AccessPanel extends ConsumerStatefulWidget {
  const AccessPanel({super.key});

  @override
  ConsumerState<AccessPanel> createState() => _AccessPanelState();
}

class _AccessPanelState extends ConsumerState<AccessPanel> {
  AccessMode? _draft;
  String? _reference;
  String? _status;
  int? _testedRevision;
  ProcessCancellation? _cancellation;
  bool _busy = false;

  @override
  void dispose() {
    _cancellation?.cancel();
    super.dispose();
  }

  Future<bool> _confirm(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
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
      ) ==
      true;

  Future<void> _choose(AccessMode mode) async {
    try {
      final path = await _picker.invokeMethod<String>(
        mode == AccessMode.firefox ? 'pickDirectory' : 'pickAccessFile',
      );
      if (path != null && mounted) setState(() => _reference = path);
    } catch (_) {
      if (mounted) {
        setState(
          () => _status = 'Não foi possível abrir o seletor do Windows.',
        );
      }
    }
  }

  Future<T> _held<T>(Future<T> Function() action) {
    final service = ref.read(executionServiceProvider);
    if (service is! ExecutionPipeline) {
      throw const ExecutionFailure(ExecutionIssue.database);
    }
    return service.prepareDispatch(action);
  }

  Future<void> _record(LogOperation operation, LogOutcome outcome) async {
    if (!mounted) return;
    try {
      await ref.read(technicalLogProvider).append([
        (
          recordedAt: DateTime.now(),
          component: LogComponent.access,
          level:
              {
                LogOutcome.succeeded,
                LogOutcome.consultationOnly,
              }.contains(outcome)
              ? LogLevel.info
              : LogLevel.warn,
          operation: operation,
          outcome: outcome,
          durationMs: null,
          exitCode: null,
          queueEvent: null,
        ),
      ]);
    } catch (_) {
      // A disponibilidade dos logs não altera o resultado da operação.
    }
  }

  Future<void> _perform(
    LogOperation operation,
    Future<(String, LogOutcome)> Function() action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    String status;
    LogOutcome outcome;
    try {
      (status, outcome) = await action();
    } on AccessFailure catch (error) {
      status = error.problem.label;
      outcome = error.problem == AccessProblem.changed
          ? LogOutcome.sourceChanged
          : LogOutcome.unavailable;
    } on ExecutionFailure catch (error) {
      status = error.issue.label;
      outcome = error.issue == ExecutionIssue.busy
          ? LogOutcome.busy
          : LogOutcome.failed;
    } on QueryFailure catch (error) {
      (status, outcome) = switch (error.problem) {
        QueryProblem.authentication => (
          'O provedor exige autenticação.',
          LogOutcome.authentication,
        ),
        QueryProblem.robot => (
          'O provedor exige verificação humana.',
          LogOutcome.humanVerification,
        ),
        QueryProblem.captcha => (
          'O provedor exige CAPTCHA.',
          LogOutcome.humanVerification,
        ),
        QueryProblem.accessSourceChanged => (
          AccessProblem.changed.label,
          LogOutcome.sourceChanged,
        ),
        QueryProblem.sessionExpired => (
          'A sessão expirou. Revise a fonte autorizada.',
          LogOutcome.expired,
        ),
        QueryProblem.accessDenied => (
          'O provedor recusou o acesso.',
          LogOutcome.authentication,
        ),
        QueryProblem.providerLimit || QueryProblem.rateLimit => (
          'O provedor limitou as solicitações.',
          LogOutcome.limited,
        ),
        QueryProblem.network => (
          'Não foi possível conectar ao provedor.',
          LogOutcome.network,
        ),
        QueryProblem.missingEngine || QueryProblem.start => (
          'O yt-dlp está indisponível.',
          LogOutcome.engineUnavailable,
        ),
        QueryProblem.cancelled => ('Consulta cancelada.', LogOutcome.cancelled),
        QueryProblem.timeout => (
          'A consulta excedeu o tempo de espera.',
          LogOutcome.timeout,
        ),
        _ => (
          'Não foi possível concluir a consulta de metadados.',
          LogOutcome.failed,
        ),
      };
    } catch (_) {
      status = 'Não foi possível concluir a operação de acesso.';
      outcome = LogOutcome.failed;
    }
    await _record(operation, outcome);
    if (mounted) {
      setState(() {
        _busy = false;
        _status = status;
      });
    }
  }

  Future<void> _save(AccessMode mode) async {
    final source = mode == AccessMode.anonymous ? null : _reference;
    if (mode != AccessMode.anonymous &&
        !await _confirm(
          'Autorizar fonte de acesso?',
          'O MediaFlow verificará a fonte selecionada. O yt-dlp poderá usá-la nas consultas e operações de mídia que você iniciar.',
        )) {
      return;
    }
    if (!mounted) return;
    await _perform(LogOperation.configuration, () async {
      final access = ref.read(youtubeAccessProvider)!;
      await _held(() => access.save(mode, source));
      if (mounted) {
        _testedRevision = null;
        _draft = null;
        _reference = null;
        ref.invalidate(_accessState);
      }
      return (
        'Configuração salva. Acesso ainda não testado.',
        LogOutcome.succeeded,
      );
    });
  }

  Future<void> _test() async {
    final link = await showDialog<YoutubeLink>(
      context: context,
      builder: (_) => const _AccessTestDialog(),
    );
    if (link == null || !mounted) return;
    _testedRevision = null;
    await _perform(LogOperation.accessTest, () async {
      final metadata = ref.read(metadataServiceProvider);
      final access = ref.read(youtubeAccessProvider)!;
      if (metadata is! YoutubeMetadataService) {
        throw StateError('Serviço indisponível');
      }
      final cancellation = _cancellation = ProcessCancellation();
      try {
        return await _held(() async {
          final session = await access.session();
          await session.verify();
          await metadata.queryWithAccess(
            link,
            QueryKind.video,
            cancellation,
            session: session,
          );
          if (mounted) _testedRevision = session.revision;
          return session.authenticated
              ? (
                  'Consulta concluída. A validade da sessão não pôde ser comprovada.',
                  LogOutcome.consultationOnly,
                )
              : (
                  'Consulta de metadados disponível sem autenticação.',
                  LogOutcome.succeeded,
                );
        });
      } finally {
        _cancellation = null;
      }
    });
  }

  Future<void> _reauthorize(int batch, int revision) async {
    if (!await _confirm(
      'Autorizar a fonte atual para o lote $batch?',
      'Os itens autorizados e as preferências de saída do lote serão preservados. A retomada continua sendo manual.',
    )) {
      return;
    }
    if (!mounted) return;
    await _perform(LogOperation.configuration, () async {
      final access = ref.read(youtubeAccessProvider)!;
      await _held(() => access.repository.reauthorizeBatch(batch, revision));
      if (mounted) ref.invalidate(pendingBatchesProvider);
      return (
        'Fonte atual autorizada para o lote $batch.',
        LogOutcome.succeeded,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(_accessState);
    final data = state.value;
    final mode = _draft ?? data?.mode ?? AccessMode.anonymous;
    final tested = _testedRevision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Acesso ao YouTube',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        Card.outlined(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (state.isLoading) const LinearProgressIndicator(),
                if (state.hasError)
                  const Text(
                    'Não foi possível carregar a configuração de acesso.',
                  ),
                if (data != null) ...[
                  RadioGroup<AccessMode>(
                    groupValue: mode,
                    onChanged: (value) => setState(() {
                      _draft = value;
                      _reference = null;
                    }),
                    child: Column(
                      children: [
                        for (final item in AccessMode.values)
                          RadioListTile(
                            value: item,
                            title: Text(item.label),
                            enabled:
                                !_busy &&
                                (item != AccessMode.firefox || data.firefox),
                            subtitle:
                                item == AccessMode.firefox && !data.firefox
                                ? const Text(
                                    'Perfil do Firefox indisponível neste dispositivo.',
                                  )
                                : null,
                          ),
                      ],
                    ),
                  ),
                  if (mode == AccessMode.firefox)
                    Text(
                      data.firefox
                          ? 'Firefox · selecione o perfil autorizado.'
                          : 'Perfil do Firefox indisponível.',
                    ),
                  if (mode != AccessMode.anonymous) ...[
                    const SizedBox(height: 8),
                    if (_reference != null)
                      const Text('Fonte selecionada para confirmação.')
                    else if (_draft == null)
                      const Text('Referência protegida neste dispositivo.'),
                    OutlinedButton(
                      onPressed:
                          _busy || (mode == AccessMode.firefox && !data.firefox)
                          ? null
                          : () => _choose(mode),
                      child: Text(
                        mode == AccessMode.firefox
                            ? 'Selecionar perfil Firefox'
                            : 'Selecionar arquivo local',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        onPressed:
                            _busy ||
                                (_reference == null &&
                                    (mode != AccessMode.anonymous ||
                                        _draft == null))
                            ? null
                            : () => _save(mode),
                        child: const Text('Salvar'),
                      ),
                      OutlinedButton(
                        onPressed: _busy || _draft != null || _reference != null
                            ? null
                            : _test,
                        child: const Text('Testar acesso'),
                      ),
                      TextButton(
                        onPressed: _busy || data.mode == AccessMode.anonymous
                            ? null
                            : () => _save(AccessMode.anonymous),
                        child: const Text('Desconectar'),
                      ),
                    ],
                  ),
                  if (tested != null)
                    for (final batch
                        in ref.watch(pendingBatchesProvider).value ?? const [])
                      if ({
                        ExecutionIssue.authentication,
                        ExecutionIssue.accessSourceChanged,
                        ExecutionIssue.sessionExpired,
                      }.contains(batch.issue))
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _reauthorize(batch.id, tested),
                          child: Text(
                            'Autorizar a fonte atual para o lote ${batch.id}',
                          ),
                        ),
                ],
                if (_busy)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Verificando acesso',
                  ),
                if (_cancellation case final signal?)
                  TextButton(
                    onPressed: signal.cancel,
                    child: const Text('Cancelar consulta'),
                  ),
                if (_status == null && !_busy)
                  const Text('Acesso ainda não testado.'),
                if (_status case final status?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(liveRegion: true, child: Text(status)),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _AccessTestDialog extends StatefulWidget {
  const _AccessTestDialog();
  @override
  State<_AccessTestDialog> createState() => _AccessTestDialogState();
}

class _AccessTestDialogState extends State<_AccessTestDialog> {
  final _input = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      final link = YoutubeLink.parse(_input.text);
      if (link.videoId == null) throw const LinkFailure(LinkProblem.invalid);
      Navigator.pop(context, link);
    } on LinkFailure {
      setState(() => _error = 'Informe o link de um vídeo do YouTube.');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Testar acesso'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Use um vídeo próprio ou autorizado. O teste consulta metadados sem baixar mídia.',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _input,
          autofocus: true,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: 'Link autorizado',
            errorText: _error,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Autorizar consulta')),
    ],
  );
}
