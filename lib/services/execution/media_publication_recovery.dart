import '../../domain/execution/authorized_queue.dart';
import '../../domain/execution/execution.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../catalog/local_media_validation.dart';
import '../engines/engine_manager.dart';
import '../process/process_runner.dart';
import 'external_media.dart';
import 'windows_publication.dart';

/// Chamado somente enquanto o serviço de execução possui a trava do perfil.
final class MediaPublicationRecovery {
  const MediaPublicationRecovery(
    this.queue,
    this.repository,
    this.settings,
    this.engines,
    this.runner,
    this.publication,
  );

  final AuthorizedQueue queue;
  final ExecutionRepository repository;
  final InfrastructureSettingsRepository settings;
  final EngineManager engines;
  final ProcessRunner runner;
  final WindowsPublication publication;

  Future<void> recoverWhileHeld() async {
    await queue.recoverAttempts();
    final jobs = repository;
    if (jobs is! ExecutionRecoveryRepository) return;
    final recovery = jobs as ExecutionRecoveryRepository;
    final pending = await recovery.pendingPublications();
    if (pending.isEmpty) return;
    final ffprobe = (await engines.resolveEngine(
      EngineKind.ffprobe,
      await settings.load(),
    )).executable;
    for (final candidate in pending) {
      await publication.reconcile(
        candidate,
        validate: (file, media) async {
          if (ffprobe == null) return false;
          final probe = await FfMedia(
            runner,
          ).inspect(ffprobe, file, ProcessCancellation());
          return await matchesEbmlContainer(file.value, media.format) &&
              validateProbe(
                    probe.json,
                    media,
                    diskBytes: candidate.intent.observation.bytes,
                  ) ==
                  ArtifactValidity.valid;
        },
        confirm: () => _record(() => recovery.confirmRecovered(candidate)),
        reopen: () => _record(() => recovery.reopenRecovered(candidate)),
      );
    }
  }

  Future<void> _record(Future<void> Function() operation) async {
    try {
      await operation();
    } on ExecutionFailure {
      rethrow;
    } catch (_) {
      throw const ExecutionFailure(ExecutionIssue.database);
    }
  }
}
