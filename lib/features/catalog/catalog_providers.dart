import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database_startup.dart';
import '../../core/technical_services.dart';
import '../../core/windows_path.dart';
import '../../data/sqlite/sqlite_catalog_repository.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../data/sqlite/sqlite_workspace_repository.dart';
import '../../data/sqlite/sqlite_media_maintenance.dart';
import '../../domain/catalog/catalog_repository.dart';
import '../../domain/catalog/workspace.dart';
import '../../services/catalog/download_planner.dart';
import '../../services/catalog/local_media_validation.dart';
import '../../services/catalog/windows_planning_paths.dart';
import '../../services/catalog/youtube_metadata_service.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => SqliteCatalogRepository(
    ref.watch(infrastructureSettingsProvider).location,
  ),
);
final workspaceRepositoryProvider = Provider<WorkspaceRepository>(
  (ref) => SqliteWorkspaceRepository(
    ref.watch(infrastructureSettingsProvider).location,
  ),
);
final mediaMaintenanceProvider = Provider<SqliteMediaMaintenance>(
  (ref) => SqliteMediaMaintenance(
    ref.watch(infrastructureSettingsProvider).location,
  ),
);

final workspaceProvider = FutureProvider<WorkspaceSnapshot>(
  (ref) => ref.watch(workspaceRepositoryProvider).load(),
  retry: (_, _) => null,
);
final defaultCatalogDestinationProvider = FutureProvider<WindowsPath?>(
  (ref) async =>
      (await ref.watch(infrastructureSettingsProvider).load()).destination,
  retry: (_, _) => null,
);
final _engineProvider = Provider(
  (ref) => EngineManager(
    ref.watch(desktopProcessRunnerProvider),
    const WindowsEngineFiles(),
  ),
);
final metadataServiceProvider = Provider<MetadataService>((ref) {
  final settings = ref.watch(infrastructureSettingsProvider);
  final queue = SqliteAuthorizedQueue(settings.location);
  return YoutubeMetadataService(
    settings,
    ref.watch(_engineProvider),
    ref.watch(desktopProcessRunnerProvider),
    blockedUntil: queue.providerBlockedUntil,
    recordProviderLimit: queue.noteProviderLimit,
    access: ref.watch(youtubeAccessProvider),
  );
});
final downloadPlannerProvider = Provider(
  (ref) => DownloadPlanner(
    ref.watch(catalogRepositoryProvider),
    const WindowsPlanningPaths(),
    LocalMediaValidation(
      ref.watch(infrastructureSettingsProvider),
      ref.watch(_engineProvider),
      ref.watch(desktopProcessRunnerProvider),
    ),
  ),
);
final queuedPlansProvider = FutureProvider.autoDispose<List<QueuedPlan>>(
  (ref) => ref.watch(catalogRepositoryProvider).queued(),
  retry: (_, _) => null,
);
