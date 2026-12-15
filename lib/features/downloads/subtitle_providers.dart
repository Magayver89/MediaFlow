import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/database_startup.dart';
import '../../core/technical_services.dart';
import '../../data/sqlite/sqlite_subtitle_repository.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../data/sqlite/sqlite_execution_repository.dart';
import '../../domain/catalog/subtitle_repository.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/execution/subtitle_service.dart';
import '../../services/execution/media_publication_recovery.dart';
import '../../services/execution/windows_publication.dart';
import '../catalog/catalog_providers.dart';

final subtitleRepositoryProvider = Provider<SubtitleRepository>(
  (ref) => SqliteSubtitleRepository(
    ref.watch(infrastructureSettingsProvider).location,
  ),
);

final subtitleServiceProvider = Provider<SubtitleService>((ref) {
  final settings = ref.watch(infrastructureSettingsProvider);
  final runner = ref.watch(desktopProcessRunnerProvider);
  final engines = EngineManager(runner, const WindowsEngineFiles());
  final queue = SqliteAuthorizedQueue(settings.location);
  return SubtitleService(
    ref.watch(subtitleRepositoryProvider),
    ref.watch(metadataServiceProvider),
    settings,
    engines,
    runner,
    p.windows.join(p.windows.dirname(settings.location), 'execution.lock'),
    onProviderLimit: queue.noteProviderLimit,
    access: ref.watch(youtubeAccessProvider),
    mediaRecovery: MediaPublicationRecovery(
      queue,
      SqliteExecutionRepository(settings.location),
      settings,
      engines,
      runner,
      const WindowsPublication(),
    ),
  );
});

final subtitleEntriesProvider = FutureProvider.autoDispose
    .family<List<SubtitleEntry>, int?>(
      (ref, artifactId) =>
          ref.watch(subtitleRepositoryProvider).entries(artifactId: artifactId),
      retry: (_, _) => null,
    );
