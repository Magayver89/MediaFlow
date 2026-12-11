import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/database_startup.dart';
import '../../data/sqlite/sqlite_execution_repository.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../domain/execution/authorized_queue.dart';
import '../../domain/execution/execution.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/execution/execution_pipeline.dart';
import '../../services/execution/encoder_diagnostics.dart';
import '../../services/process/process_runner.dart';
import '../../services/process/windows_process_runner.dart';
import '../catalog/catalog_providers.dart';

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
  final runner = WindowsProcessRunner();
  return ExecutionPipeline(
    ref.watch(executionRepositoryProvider),
    settings,
    EngineManager(runner, const WindowsEngineFiles()),
    runner,
    p.windows.join(p.windows.dirname(settings.location), 'execution.lock'),
    encoderDiagnostics: EncoderDiagnostics(runner),
    loadConversion: settings.loadConversion,
    queue: SqliteAuthorizedQueue(settings.location),
  );
});

final pendingBatchesProvider = FutureProvider<List<AuthorizedBatch>>((ref) {
  final service = ref.watch(executionServiceProvider);
  return service is ResumableExecutionService ? service.pendingBatches() : [];
}, retry: (_, _) => null);

typedef ExecutionView = ({
  bool active,
  ExecutionProgress? progress,
  String? message,
  Set<int> authorized,
});

final executionControllerProvider =
    NotifierProvider<ExecutionController, ExecutionView>(
      ExecutionController.new,
    );

class ExecutionController extends Notifier<ExecutionView> {
  ProcessCancellation? _cancellation;

  @override
  ExecutionView build() {
    ref.onDispose(() => _cancellation?.cancel());
    return (active: false, progress: null, message: null, authorized: const {});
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
    _cancellation = cancellation;
    state = (
      active: true,
      progress: null,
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
            message: null,
            authorized: authorized,
          );
        }
      }

      void changed() {
        if (ref.mounted) _refresh();
      }

      final tasks = batchId != null && service is ResumableExecutionService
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
    if (!ref.mounted) return;
    _cancellation = null;
    state = (
      active: false,
      progress: null,
      message: message,
      authorized: const {},
    );
    _refresh();
  }

  void cancel() => _cancellation?.cancel();

  void _refresh() {
    ref.invalidate(executionTasksProvider);
    ref.invalidate(pendingBatchesProvider);
    ref.invalidate(queuedPlansProvider);
    ref.invalidate(workspaceProvider);
  }
}
