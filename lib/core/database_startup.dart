import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sqlite/sqlite_infrastructure_settings.dart';

final infrastructureSettingsProvider = Provider<SqliteInfrastructureSettings>(
  (ref) => SqliteInfrastructureSettings.windows(),
);

final databaseStartupProvider = FutureProvider<DatabaseStatus>(
  (ref) async => ref.watch(infrastructureSettingsProvider).initialize(),
  retry: (_, _) => null,
);
