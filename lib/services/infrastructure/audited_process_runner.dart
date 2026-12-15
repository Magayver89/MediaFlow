import 'package:path/path.dart' as p;

import '../../data/sqlite/sqlite_technical_log.dart';
import '../../data/sqlite/sqlite_managed_updates.dart';
import '../../domain/infrastructure/technical_log.dart';
import '../../domain/execution/execution.dart';
import '../../core/windows_path.dart';
import 'managed_bundle.dart';
import 'application_update_journal.dart';
import 'official_releases.dart';
import '../process/process_runner.dart';

final class AuditedProcessRunner implements ProcessRunner {
  const AuditedProcessRunner(this.delegate, this.log, this.updates);
  final ProcessRunner delegate;
  final SqliteTechnicalLog log;
  final SqliteManagedUpdates updates;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    final clock = Stopwatch()..start();
    Future<ProcessReport> invoke() =>
        delegate.run(request, cancellation: cancellation, onOutput: onOutput);
    final ProcessReport result =
        await withEngineActivity(updates.path, () async {
          if (await ApplicationUpdateJournal(updates.path).pending()) {
            return const ProcessReport(
              ProcessOutcome.startFailed,
              systemError: 32,
            );
          }
          return _verified(request, invoke);
        }).onError<ExecutionFailure>(
          (error, _) =>
              const ProcessReport(ProcessOutcome.startFailed, systemError: 32),
        );
    final component = switch (p.windows
        .basename(request.executable.value)
        .toLowerCase()) {
      'yt-dlp.exe' => LogComponent.ytDlp,
      'ffmpeg.exe' => LogComponent.ffmpeg,
      'ffprobe.exe' => LogComponent.ffprobe,
      'deno.exe' => LogComponent.deno,
      _ => LogComponent.application,
    };
    final success =
        result.outcome == ProcessOutcome.exited && result.exitCode == 0;
    try {
      await log.append([
        (
          recordedAt: DateTime.now(),
          level: success ? LogLevel.info : LogLevel.warn,
          component: component,
          operation: LogOperation.process,
          outcome: switch (result.outcome) {
            ProcessOutcome.cancelled => LogOutcome.cancelled,
            ProcessOutcome.timedOut => LogOutcome.timeout,
            ProcessOutcome.startFailed => LogOutcome.engineUnavailable,
            ProcessOutcome.exited =>
              success ? LogOutcome.succeeded : LogOutcome.failed,
          },
          durationMs: clock.elapsedMilliseconds,
          exitCode: result.exitCode,
          queueEvent: null,
        ),
      ]);
    } catch (_) {
      // A indisponibilidade do registro técnico não altera o resultado do motor.
    }
    return result;
  }

  Future<ProcessReport> _verified(
    ProcessRequest request,
    Future<ProcessReport> Function() invoke,
  ) async {
    const denied = ProcessReport(ProcessOutcome.startFailed, systemError: 5);
    final root = managedRoot(updates.path);
    final owners = <UpdateComponent, List<WindowsPath>>{};
    for (final path in [request.executable, ...request.dependencies]) {
      if (!p.windows.isWithin(root.identity, path.identity)) continue;
      final name = p.windows.basename(path.identity);
      final owner = UpdateComponent.values
          .where(
            (component) =>
                component.engines.any((engine) => engine.executable == name),
          )
          .singleOrNull;
      if (owner == null) return denied;
      (owners[owner] ??= []).add(path);
    }
    if (owners.isEmpty) return invoke();
    final groups = owners.entries.toList();
    Future<ProcessReport> verifyAt(int index) async {
      if (index == groups.length) return invoke();
      final group = groups[index];
      final selected = await updates.selection(group.key);
      if (selected.active case final proof?) {
        final bundle = ManagedBundle.decode(group.key, proof);
        if (group.value.every(
          (path) => bundle.files.keys.any(
            (kind) => bundle.executable(root, kind).identity == path.identity,
          ),
        )) {
          return bundle.withVerified(root, (_) => verifyAt(index + 1));
        }
      }
      return denied;
    }

    try {
      return await verifyAt(0);
    } catch (_) {
      return denied;
    }
  }
}
