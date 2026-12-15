import '../../core/windows_path.dart';
import '../../data/sqlite/sqlite_infrastructure_settings.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../engines/engine_manager.dart';
import '../process/process_runner.dart';
import 'windows_storage_probe.dart';
import 'managed_bundle.dart';

final class InfrastructureReport {
  const InfrastructureReport({
    required this.database,
    required this.settings,
    required this.engines,
    required this.storage,
  });

  final DatabaseStatus database;
  final InfrastructureSettings? settings;
  final List<EngineStatus> engines;
  final StorageStatus? storage;

  bool get ready =>
      database.problem == null &&
      engines.length == EngineKind.values.length &&
      engines.every((engine) => engine.state == EngineState.available) &&
      storage?.state == StorageState.writable &&
      storage?.availableBytes != null;
}

abstract interface class InfrastructureDiagnostics {
  Future<InfrastructureReport> inspect({ProcessCancellation? cancellation});
  Future<void> configure(InfrastructurePath key, String? path);
}

final class LocalInfrastructureDiagnostics
    implements InfrastructureDiagnostics {
  LocalInfrastructureDiagnostics(this._settings, this._engines, this._storage);

  final SqliteInfrastructureSettings _settings;
  final EngineManager _engines;
  final StorageProbe _storage;

  @override
  Future<InfrastructureReport> inspect({
    ProcessCancellation? cancellation,
  }) async {
    final database = await _settings.initialize();
    if (database.problem != null) {
      return InfrastructureReport(
        database: database,
        settings: null,
        engines: [],
        storage: null,
      );
    }
    final settings = await _settings.load();
    final (engines, storage) = await (
      _engines.inspect(settings, cancellation: cancellation),
      _storage.inspect(settings.destination),
    ).wait;
    return InfrastructureReport(
      database: database,
      settings: settings,
      engines: engines,
      storage: storage,
    );
  }

  @override
  Future<void> configure(InfrastructurePath key, String? path) {
    final parsed = path == null
        ? null
        : WindowsPath.parse(
            path,
            localOnly: key != InfrastructurePath.destination,
          );
    if (key == InfrastructurePath.destination) {
      return _settings.setPath(key, parsed);
    }
    return withEngineActivity(
      _settings.location,
      () => _settings.setPath(key, parsed),
      updating: true,
    );
  }
}
