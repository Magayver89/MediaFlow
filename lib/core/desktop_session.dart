import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../data/sqlite/sqlite_authorized_queue.dart';
import '../domain/catalog/link_review.dart';
import '../domain/execution/authorized_queue.dart';
import '../domain/execution/execution.dart';
import '../domain/settings/desktop_preference.dart';
import '../features/downloads/execution_controller.dart';
import '../services/execution/batch_scheduler.dart';
import 'database_startup.dart';
import 'desktop_platform.dart';
import 'desktop_preferences.dart';

final clipboardSuggestionProvider =
    NotifierProvider<ClipboardSuggestion, List<String>>(
      ClipboardSuggestion.new,
    );

class ClipboardSuggestion extends Notifier<List<String>> {
  Digest? _last;
  final _elapsed = Stopwatch()..start();
  int _lastAt = 0;

  @override
  List<String> build() => const [];

  void receive(String input) {
    final urls = LinkReview.parse(input).links.map((link) => link.canonical);
    if (urls.isEmpty) return;
    final fingerprint = sha256.convert(
      utf8.encode((urls.toList()..sort()).join('\n')),
    );
    final now = _elapsed.elapsedMilliseconds;
    if (_last == fingerprint && now - _lastAt < 5000) return;
    _last = fingerprint;
    _lastAt = now;
    state = List.unmodifiable(urls);
  }

  void clear() => state = const [];

  void disable() {
    _last = null;
    clear();
  }
}

final desktopQueueStoreProvider = Provider<SqliteAuthorizedQueue>(
  (ref) =>
      SqliteAuthorizedQueue(ref.watch(infrastructureSettingsProvider).location),
);

class DesktopSession extends ConsumerStatefulWidget {
  const DesktopSession({
    super.key,
    required this.openDownloads,
    required this.child,
  });

  final VoidCallback openDownloads;
  final Widget child;

  static Future<void> requestExit(BuildContext context) async {
    final session = context.findAncestorStateOfType<_DesktopSessionState>();
    if (session != null) await session.close();
  }

  @override
  ConsumerState<DesktopSession> createState() => _DesktopSessionState();
}

class _DesktopSessionState extends ConsumerState<DesktopSession> {
  late final DesktopPlatform _platform = ref.read(desktopPlatformProvider);
  Set<DesktopPreference> _options = const {};
  Timer? _resumeTimer;
  DateTime? _deadline;
  Future<int>? _notificationCursor;
  int _notified = 0;
  String? _menuSignature;
  bool _closing = false;
  bool _claimingClipboard = false;
  RandomAccessFile? _clipboardLock;
  RandomAccessFile? _exitLock;
  late final _lockPath = p.windows.join(
    p.windows.dirname(ref.read(infrastructureSettingsProvider).location),
    'execution.lock',
  );

  @override
  void initState() {
    super.initState();
    _platform.listen(_event);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.listenManual(
        desktopPreferencesProvider,
        (_, next) => _configure(next.asData?.value ?? const {}),
        fireImmediately: true,
      );
      unawaited(_acquireClipboardLease());
    });
  }

  Future<void> _acquireClipboardLease() async {
    if (_claimingClipboard || _clipboardLock != null) return;
    _claimingClipboard = true;
    RandomAccessFile? lock;
    try {
      // Somente a janela que detém o byte 3 pode observar ou alterar o consentimento.
      lock = await File(_lockPath).open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive, 3, 4);
      if (!mounted) return;
      _clipboardLock = lock;
      ref.read(clipboardOwnerProvider.notifier).acquired();
      // Outra janela pode ter alterado o consentimento antes de liberar o byte.
      ref.invalidate(desktopPreferencesProvider);
    } on FileSystemException {
      // A janela continua disponível sem observar a área de transferência.
    } finally {
      if (lock != _clipboardLock) await lock?.close();
      _claimingClipboard = false;
    }
  }

  void _configure(Set<DesktopPreference> options) {
    final notifications = options.contains(DesktopPreference.notifications);
    if (notifications && _notificationCursor == null) {
      _notificationCursor = _readCursor();
    } else if (!notifications) {
      _notificationCursor = null;
      _notified = 0;
    }
    _options = options;
    final clipboard =
        _clipboardLock != null && options.contains(DesktopPreference.clipboard);
    if (!clipboard) ref.read(clipboardSuggestionProvider.notifier).disable();
    unawaited(
      _platform
          .send('configure', {
            'enabled': true,
            'clipboard': clipboard,
            'minimize': options.contains(DesktopPreference.minimize),
            'notifications': notifications,
          })
          .then((ready) {
            if (!ready &&
                mounted &&
                clipboard &&
                _options.contains(DesktopPreference.clipboard)) {
              _message('O monitor de links copiados está indisponível.');
            }
          }),
    );
  }

  Future<int> _readCursor() async {
    try {
      return await ref.read(desktopQueueStoreProvider).desktopEventCursor();
    } catch (_) {
      // Sem marco persistido, a sessão não pode distinguir eventos antigos.
      return -1;
    }
  }

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _platform.listen(null);
    final clipboardLock = _clipboardLock;
    unawaited(
      _platform.send('configure', {'enabled': false}).whenComplete(() async {
        await clipboardLock?.close();
      }),
    );
    unawaited(_exitLock?.close());
    super.dispose();
  }

  void _message(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  void _event(DesktopEvent event, String? text) {
    if (!mounted || _closing) return;
    switch (event) {
      case DesktopEvent.clipboard:
        if (text != null &&
            _clipboardLock != null &&
            _options.contains(DesktopPreference.clipboard)) {
          ref.read(clipboardSuggestionProvider.notifier).receive(text);
        }
      case DesktopEvent.focus:
        unawaited(_acquireClipboardLease());
      case DesktopEvent.openDownloads:
        if (_options.contains(DesktopPreference.notifications)) {
          widget.openDownloads();
        }
      case DesktopEvent.pause:
        final run = ref.read(executionControllerProvider);
        if (run.active && run.transition == null) {
          ref.read(executionControllerProvider.notifier).pause();
        }
      case DesktopEvent.resume:
        final batch = ref
            .read(pendingBatchesProvider)
            .asData
            ?.value
            .firstOrNull;
        if (!ref.read(executionControllerProvider).active &&
            batch != null &&
            _canResume(batch)) {
          unawaited(
            ref
                .read(executionControllerProvider.notifier)
                .start(
                  batch.pending,
                  keepOriginal: batch.keepOriginal,
                  batchId: batch.id,
                ),
          );
        }
      case DesktopEvent.stop:
        ref.read(executionControllerProvider.notifier).cancel();
      case DesktopEvent.close:
        unawaited(close());
    }
  }

  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    try {
      final controller = ref.read(executionControllerProvider.notifier);
      if (ref.read(executionControllerProvider).active) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            title: const Text('Sair do MediaFlow?'),
            content: const Text(
              'A fila ainda está ativa. As pendências ficam disponíveis para '
              'continuar quando você abrir o MediaFlow novamente.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Cancelar saída'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Parar com segurança e sair'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        _message('Aguardando o encerramento seguro da fila…');
        await controller.stopAndWait();
      }
      if (!mounted) return;
      final lock = await File(_lockPath).open(mode: FileMode.append);
      try {
        // Os bytes da fila e dos motores cobrem também publicação de legendas
        // e manutenção. O byte da janela pertence ao boot até o fim do processo.
        await lock.lock(FileLock.exclusive, 0, 2);
        if (!mounted) return;
        _exitLock = lock;
        if (await _platform.send('close')) return;
        _exitLock = null;
        _message('Não foi possível fechar a janela com segurança.');
      } finally {
        if (_exitLock != lock) await lock.close();
      }
    } on FileSystemException {
      if (mounted) {
        _message('Uma operação do perfil está ativa. Aguarde para sair.');
      }
    } finally {
      if (_exitLock == null) _closing = false;
    }
  }

  bool get _waitingForProvider => _deadline?.isAfter(DateTime.now()) == true;

  bool _canResume(AuthorizedBatch batch) =>
      !_waitingForProvider &&
      (batch.issue?.stopsBatch != true ||
          batch.issue == ExecutionIssue.providerLimit);

  Future<void> _notify(int batch) async {
    final cursor = _notificationCursor;
    if (cursor == null) return;
    final store = ref.read(desktopQueueStoreProvider);
    try {
      final initial = await cursor;
      if (initial < 0 || !mounted || _notificationCursor != cursor) return;
      final after = initial > _notified ? initial : _notified;
      final outcome = await store.desktopOutcome(batch, after);
      if (!mounted ||
          _notificationCursor != cursor ||
          outcome == null ||
          outcome.event <= _notified) {
        return;
      }
      _notified = outcome.event;
      final text = desktopNotification(outcome);
      if (text != null) {
        final settings = ref.read(infrastructureSettingsProvider);
        final persisted = await settings.loadDesktopPreferences();
        if (mounted &&
            _notificationCursor == cursor &&
            persisted.contains(DesktopPreference.notifications)) {
          await _platform.send('notify', text);
        }
      }
    } catch (_) {
      // O resultado fica no SQLite para consulta pela interface.
    }
  }

  void _setMenu(
    ExecutionView run,
    AuthorizedBatch? batch,
    List<ExecutionTask> tasks,
    DateTime? deadline,
  ) {
    if (deadline != _deadline) {
      _resumeTimer?.cancel();
      _deadline = deadline;
      if (deadline != null && _waitingForProvider) {
        _resumeTimer = Timer(deadline.difference(DateTime.now()), () {
          if (mounted) setState(() {});
        });
      }
    }
    var download = 0;
    var processing = 0;
    var pending = 0;
    for (final task in tasks) {
      if (!run.authorized.contains(task.id)) continue;
      if (!task.stage.running && task.stage != ExecutionStage.waiting) continue;
      final stage = run.progressByJob[task.id]?.stage ?? task.stage;
      switch (stage) {
        case ExecutionStage.downloading:
        case ExecutionStage.downloadingAudio:
        case ExecutionStage.downloadingVideo:
          download++;
        case ExecutionStage.merging:
        case ExecutionStage.converting:
        case ExecutionStage.validating:
        case ExecutionStage.publishing:
          processing++;
        case ExecutionStage.waiting:
        case ExecutionStage.processingQueued:
          pending++;
        default:
          break;
      }
    }
    final summary = run.active
        ? '$download baixando · $processing processando · $pending aguardando'
        : batch == null
        ? 'Nenhuma execução ativa'
        : !_canResume(batch)
        ? 'Fila bloqueada · ${batch.pending.length} pendentes'
        : 'Fila pausada · ${batch.pending.length} pendentes';
    final pause = run.active && run.transition == null;
    final resume = !run.active && batch != null && _canResume(batch);
    final stop = run.active && run.transition != BatchCommand.stop;
    final signature = '$summary/$pause/$resume/$stop';
    if (signature == _menuSignature) return;
    _menuSignature = signature;
    unawaited(
      _platform.send('menu', {
        'summary': summary,
        'pause': pause,
        'resume': resume,
        'stop': stop,
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final run = ref.watch(executionControllerProvider);
    final batch = ref.watch(pendingBatchesProvider).asData?.value.firstOrNull;
    final tasks =
        ref.watch(executionTasksProvider).asData?.value ??
        const <ExecutionTask>[];
    final overview = ref.watch(queueOverviewProvider(run.batchId ?? batch?.id));
    ref.listen(executionControllerProvider, (previous, next) {
      if (previous?.active == true && !next.active && next.batchId != null) {
        unawaited(_notify(next.batchId!));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _setMenu(run, batch, tasks, overview.asData?.value?.retryNotBefore);
      }
    });
    return widget.child;
  }
}

String? desktopNotification(DesktopBatchOutcome outcome) {
  if (outcome.issue?.stopsBatch == true) {
    return 'Fila bloqueada. Abra o MediaFlow para verificar.';
  }
  if (outcome.completed &&
      outcome.succeeded == outcome.total &&
      outcome.total > 0) {
    return outcome.completedPlaylists == 1
        ? 'Playlist concluída. ${outcome.succeeded} de ${outcome.total} itens.'
        : 'Lote concluído. ${outcome.succeeded} de ${outcome.total} itens.';
  }
  if (outcome.completed && outcome.failures > 0) {
    return 'Lote encerrado. ${outcome.succeeded} concluídos e ${outcome.failures} com falha.';
  }
  if (outcome.completedPlaylists > 0) {
    return outcome.completedPlaylists == 1
        ? 'Uma playlist do lote foi concluída.'
        : '${outcome.completedPlaylists} playlists do lote foram concluídas.';
  }
  return null;
}
