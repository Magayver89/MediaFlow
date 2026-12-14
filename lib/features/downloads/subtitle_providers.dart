import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/database_startup.dart';
import '../../data/sqlite/sqlite_subtitle_repository.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../domain/catalog/subtitle_repository.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/execution/subtitle_service.dart';
import '../../services/process/windows_process_runner.dart';
import '../catalog/catalog_providers.dart';

final subtitleRepositoryProvider = Provider<SubtitleRepository>(
  (ref) => SqliteSubtitleRepository(
    ref.watch(infrastructureSettingsProvider).location,
  ),
);

final subtitleServiceProvider = Provider<SubtitleService>((ref) {
  final settings = ref.watch(infrastructureSettingsProvider);
  final runner = WindowsProcessRunner();
  return SubtitleService(
    ref.watch(subtitleRepositoryProvider),
    ref.watch(metadataServiceProvider),
    settings,
    EngineManager(runner, const WindowsEngineFiles()),
    runner,
    p.windows.join(p.windows.dirname(settings.location), 'execution.lock'),
    onProviderLimit: SqliteAuthorizedQueue(settings.location).noteProviderLimit,
  );
});

final subtitleEntriesProvider = FutureProvider.autoDispose
    .family<List<SubtitleEntry>, int?>(
      (ref, artifactId) =>
          ref.watch(subtitleRepositoryProvider).entries(artifactId: artifactId),
      retry: (_, _) => null,
    );
