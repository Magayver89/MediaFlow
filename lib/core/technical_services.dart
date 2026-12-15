import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../data/sqlite/sqlite_access_repository.dart';
import '../data/sqlite/sqlite_managed_updates.dart';
import '../data/sqlite/sqlite_technical_log.dart';
import '../services/infrastructure/audited_process_runner.dart';
import '../services/infrastructure/windows_reference_vault.dart';
import '../services/infrastructure/youtube_access.dart';
import '../services/process/windows_process_runner.dart';
import 'database_startup.dart';
import 'windows_path.dart';

final technicalLogProvider = Provider(
  (ref) =>
      SqliteTechnicalLog(ref.watch(infrastructureSettingsProvider).location),
);

final desktopProcessRunnerProvider = Provider(
  (ref) => AuditedProcessRunner(
    WindowsProcessRunner(),
    ref.watch(technicalLogProvider),
    ref.watch(managedUpdateStoreProvider),
  ),
);

final managedUpdateStoreProvider = Provider(
  (ref) =>
      SqliteManagedUpdates(ref.watch(infrastructureSettingsProvider).location),
);

final youtubeAccessProvider = Provider<YoutubeAccess?>((ref) {
  final settings = ref.watch(infrastructureSettingsProvider);
  if (!Platform.isWindows) return null;
  final appData = Platform.environment['APPDATA'];
  return YoutubeAccess(
    SqliteAccessRepository(settings.location),
    const WindowsReferenceVault(),
    appData == null ? null : _firefoxRoot(appData),
    privateRoot: WindowsPath.parse(
      p.windows.join(p.windows.dirname(settings.location), 'access-staging'),
      localOnly: true,
    ),
  );
});

WindowsPath? _firefoxRoot(String appData) {
  try {
    return WindowsPath.parse(
      p.windows.join(appData, 'Mozilla', 'Firefox', 'Profiles'),
      localOnly: true,
    );
  } on FormatException {
    return null;
  }
}
