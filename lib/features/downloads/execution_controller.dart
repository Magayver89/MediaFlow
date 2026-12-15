import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/database_startup.dart';
import '../../core/technical_services.dart';
import '../../data/sqlite/sqlite_execution_repository.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../domain/execution/authorized_queue.dart';
import '../../domain/execution/execution.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/execution/execution_pipeline.dart';
import '../../services/execution/batch_scheduler.dart';
import '../../services/execution/encoder_diagnostics.dart';
import '../../services/infrastructure/managed_update_recovery.dart';
import '../../services/infrastructure/application_update_journal.dart';
import '../../services/process/process_runner.dart';
import '../catalog/catalog_providers.dart';
import 'subtitle_providers.dart';

final executionRepositoryProvider = Provider<ExecutionRepository>(
  (ref) => SqliteExecutionRepository(
    ref.watch(infrastructureSettingsProvider).location,
  ),
);

final executionTasksProvider = FutureProvider.autoDispose<List<ExecutionTask>>(
  (ref) => ref.watch(executionRepositoryProvider).tasks(),
  retry: (_, _) => null,
);

final executionServiceProvider = Provider<ExecutionService>((ref) {
  final settings = ref.watch(infrastructureSettingsProvider);
  final runner = ref.watch(desktopProcessRunnerProvider);
  final access = ref.watch(youtubeAccessProvider);
  final updates = ref.watch(managedUpdateStoreProvider);
  return ExecutionPipeline(
    ref.watch(executionRepositoryProvider),
    settings,
    EngineManager(runner, const WindowsEngineFiles()),
    runner,
    p.windows.join(p.windows.dirname(settings.location), 'execution.lock'),
    encoderDiagnostics: EncoderDiagnostics(runner),
    loadConversion: settings.loadConversion,
    loadLimits: settings.loadQueueLimits,
    queue: SqliteAuthorizedQueue(settings.location),
    subtitles: ref.watch(subtitleServiceProvider),
    access: access,
    updatePending: ApplicationUpdateJournal(settings.location).pending,
    recoverUpdates: () async {
      await recoverManagedUpdateStaging(updates);
      await access?.recoverPrivateStaging();
    },
  );
});

final _queueRecoveryProvider = FutureProvider<void>((ref) async {
  final service = ref.watch(executionServiceProvider);
  final maintenance = ref.watch(mediaMaintenanceProvider);
  if (service is! ControlledExecutionService || !await service.recover()) {
    return;
  }
  try {
    await maintenance.synchronize();
    if (ref.mounted) ref.invalidate(executionTasksProvider);
  } catch (_) {
    // A biblioteca pode repetir a verificação quando o armazenamento voltar.
  }
}, retry: (_, _) => null);

final pendingBatchesProvider = FutureProvider<List<AuthorizedBatch>>((
  ref,
) async {
  final service = ref.watch(executionServiceProvider);
  await ref.watch(_queueRecoveryProvider.future);
  return service is ResumableExecutionService ? service.pendingBatches() : [];
}, retry: (_, _) => null);

final queueGroupsProvider = FutureProvider<List<QueueGroup>>((ref) async {
  final service = ref.watch(executionServiceProvider);
  await ref.watch(_queueRecoveryProvider.future);
  return service is ControlledExecutionService ? service.latestGroups() : [];
}, retry: (_, _) => null);

final queueOverviewProvider = FutureProvider.family<QueueOverview?, int?>((
  ref,
  id,
) async {
  final service = ref.watch(executionServiceProvider);
  return service is ControlledExecutionService
      ? service.overview(id: id)
      : null;
}, retry: (_, _) => null);

typedef ExecutionView = ({
  bool active,
  ExecutionProgress? progress,
  Map<int, ExecutionProgress> progressByJob,
  BatchCommand? transition,
  int? batchId,
  String? message,
  Set<int> authorized,
});

final executionControllerProvider =
    NotifierProvider<ExecutionController, ExecutionView>(
      ExecutionController.new,
    );

class ExecutionController extends Notifier<ExecutionView> {
  ProcessCancellation? _cancellation;
  BatchControl? _control;
  Completer<void>? _completion;

  Future<T> prepareDispatch<T>(Future<T> Function() prepare) {
    final service = ref.read(executionServiceProvider);
    return service is ExecutionPipeline
        ? service.prepareDispatch(prepare)
        : prepare();
  }

  @override
  ExecutionView build() {
    ref.onDispose(() => _cancellation?.cancel());
    return (
      active: false,
      progress: null,
      progressByJob: const {},
      transition: null,
      batchId: null,
      message: null,
      authorized: const {},
    );
  }

  Future<void> start(
    List<int> selected, {
    required bool keepOriginal,
    int? retryAttempt,
    int? batchId,
  }) async {
    if (state.active || selected.isEmpty) return;
    final authorized = Set<int>.unmodifiable(selected);
    final cancellation = ProcessCancellation();
    final controls = BatchControl();
    final completion = _completion = Completer<void>();
    _cancellation = cancellation;
    _control = controls;
    state = (
      active: true,
      progress: null,
      progressByJob: const {},
      transition: null,
      batchId: batchId,
      message: null,
      authorized: authorized,
    );
    String message;
    try {
      final service = ref.read(executionServiceProvider);
      void progressChanged(ExecutionProgress progress) {
        if (ref.mounted) {
          state = (
            active: true,
            progress: progress,
            progressByJob: Map.unmodifiable({
              ...state.progressByJob,
              progress.jobId: progress,
            }),
            transition: state.transition,
            batchId: controls.batchId ?? batchId,
            message: null,
            authorized: authorized,
          );
        }
      }

      void changed() {
        if (!ref.mounted) return;
        if (controls.batchId case final id? when state.batchId != id) {
          state = (
            active: state.active,
            progress: state.progress,
            progressByJob: state.progressByJob,
            transition: state.transition,
            batchId: id,
            message: state.message,
            authorized: state.authorized,
          );
        }
        _refresh();
      }

      final tasks = service is ControlledExecutionService
          ? batchId == null
                ? await service.run(
                    authorized.toList(growable: false),
                    cancellation,
                    keepOriginal: keepOriginal,
                    onProgress: progressChanged,
                    onChange: changed,
                    retryAttempt: retryAttempt,
                    control: controls,
                  )
                : await service.resume(
                    batchId,
                    cancellation,
                    onProgress: progressChanged,
                    onChange: changed,
                    control: controls,
                    only: authorized,
                  )
          : batchId != null && service is ResumableExecutionService
          ? await service.resume(
              batchId,
              cancellation,
              onProgress: progressChanged,
              onChange: changed,
            )
          : await service.run(
              authorized.toList(growable: false),
              cancellation,
              keepOriginal: keepOriginal,
              retryAttempt: retryAttempt,
              onProgress: progressChanged,
              onChange: changed,
            );
      final counts = <ExecutionStage, int>{};
      for (final task in tasks) {
        counts.update(task.stage, (n) => n + 1, ifAbsent: () => 1);
      }
      message = [
        for (final (stage, label) in [
          (ExecutionStage.done, 'concluídos'),
          (ExecutionStage.failed, 'falharam'),
          (ExecutionStage.blocked, 'bloqueados'),
          (ExecutionStage.cancelled, 'cancelados'),
        ])
          '${counts[stage] ?? 0} $label',
        if (selected.length > tasks.length)
          '${selected.length - tasks.length} aguardando',
        if (controls.command == BatchCommand.pause) 'Fila pausada',
        if (controls.command == BatchCommand.stop) 'Fila interrompida',
      ].join(' · ');
      if (tasks.lastOrNull?.issue != null &&
          (retryAttempt != null || tasks.last.issue!.stopsBatch)) {
        message += ' · ${tasks.last.issue!.label}';
      }
    } on ExecutionFailure catch (error) {
      message = error.issue.label;
    } catch (_) {
      message =
          'Não foi possível iniciar a execução. Confira a pasta de dados e o diagnóstico.';
    }
    if (!ref.mounted) {
      completion.complete();
      return;
    }
    _cancellation = null;
    _control = null;
    state = (
      active: false,
      progress: null,
      progressByJob: const {},
      transition: null,
      batchId: controls.batchId ?? batchId,
      message: message,
      authorized: const {},
    );
    _refresh();
    _completion = null;
    completion.complete();
  }

  void pause() => _request(BatchCommand.pause);

  void cancel() => _request(BatchCommand.stop);

  Future<void> stopAndWait() async {
    final completion = _completion;
    cancel();
    await completion?.future;
  }

  void _request(BatchCommand command) {
    if (!state.active ||
        state.transition == BatchCommand.stop ||
        state.transition == command) {
      return;
    }
    state = (
      active: state.active,
      progress: state.progress,
      progressByJob: state.progressByJob,
      transition: command,
      batchId: state.batchId,
      message: state.message,
      authorized: state.authorized,
    );
    final service = ref.read(executionServiceProvider);
    if (service is ControlledExecutionService) {
      switch (command) {
        case BatchCommand.pause:
          _control?.pause();
        case BatchCommand.stop:
          _control?.stop();
      }
    } else {
      _cancellation?.cancel();
    }
  }

  void pauseItem(int id) => _control?.pauseItem(id);

  Future<void> cancelItem(int id) async {
    if (state.active) {
      if (state.authorized.contains(id)) _control?.cancelItem(id);
      return;
    }
    final service = ref.read(executionServiceProvider);
    if (service is! ControlledExecutionService) return;
    try {
      await service.cancelPending(id);
    } on ExecutionFailure catch (error) {
      if (!ref.mounted || state.active) return;
      state = (
        active: false,
        progress: null,
        progressByJob: const {},
        transition: null,
        batchId: state.batchId,
        message: error.issue.label,
        authorized: const {},
      );
    }
    if (ref.mounted) _refresh();
  }

  Future<void> resumeItem(int id) async {
    if (state.active) {
      if (state.authorized.contains(id)) _control?.resumeItem(id);
      return;
    }
    final service = ref.read(executionServiceProvider);
    if (service is! ControlledExecutionService) return;
    try {
      final batch = await service.releaseItem(id);
      if (batch == null || !ref.mounted) return;
      final pending = (await service.pendingBatches())
          .where((entry) => entry.id == batch)
          .firstOrNull;
      if (pending == null || !ref.mounted) return;
      await start([id], keepOriginal: pending.keepOriginal, batchId: batch);
    } on ExecutionFailure catch (error) {
      if (!ref.mounted || state.active) return;
      state = (
        active: false,
        progress: null,
        progressByJob: const {},
        transition: null,
        batchId: state.batchId,
        message: error.issue.label,
        authorized: const {},
      );
      _refresh();
    }
  }

  void _refresh() {
    ref.invalidate(executionTasksProvider);
    ref.invalidate(pendingBatchesProvider);
    ref.invalidate(queueGroupsProvider);
    ref.invalidate(queueOverviewProvider);
    ref.invalidate(subtitleEntriesProvider);
    ref.invalidate(queuedPlansProvider);
    ref.invalidate(workspaceProvider);
  }
}
