import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;
import '../../core/windows_path.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import 'media_database.dart';
import 'sqlite_job_repository.dart';

typedef DatabaseStatus = ({
  String path,
  String? sqliteVersion,
  int? schemaVersion,
  DatabaseProblem? problem,
});

final class SqliteInfrastructureSettings
    implements InfrastructureSettingsRepository {
  SqliteInfrastructureSettings(this.location);

  factory SqliteInfrastructureSettings.windows() {
    final root = Platform.environment['LOCALAPPDATA'];
    if (root == null) throw const DatabaseFailure(DatabaseProblem.unavailable);
    return SqliteInfrastructureSettings(
      p.windows.join(
        WindowsPath.parse(root, localOnly: true).value,
        'MediaFlow',
        'data',
        'mediaflow.db',
      ),
    );
  }

  final String location;
  Future<void>? _startup;

  /// O bootstrap da P02 é o único consumidor da fila. Trabalhadores das fases
  /// seguintes devem assumir propriedade exclusiva antes de reconciliá-la.
  Future<void> bootstrap() async {
    final task = _startup ??= _withDatabase((db) {
      SqliteJobRepository(db).recoverInterrupted();
    });
    try {
      await task;
    } catch (_) {
      if (identical(_startup, task)) _startup = null;
      rethrow;
    }
  }

  Future<T> _withDatabase<T>(T Function(MediaDatabase) action) {
    final path = location;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(path));
      try {
        return action(db);
      } finally {
        db.close();
      }
    });
  }

  Future<DatabaseStatus> inspect() async {
    try {
      await bootstrap();
      final versions = await _withDatabase((db) => db.versions);
      return (
        path: location,
        sqliteVersion: versions.sqliteVersion,
        schemaVersion: versions.schemaVersion,
        problem: null,
      );
    } on DatabaseFailure catch (error) {
      return (
        path: location,
        sqliteVersion: null,
        schemaVersion: null,
        problem: error.problem,
      );
    }
  }

  @override
  Future<InfrastructureSettings> load() => _withDatabase((db) {
    final rows = db.connection.select('SELECT key, value FROM settings');
    return InfrastructureSettings({
      for (final row in rows)
        InfrastructurePath.values.byName(
          (row['key'] as String).replaceFirst('engine.', ''),
        ): WindowsPath.parse(
          row['value'] as String,
        ),
    });
  });

  @override
  Future<void> setPath(InfrastructurePath key, WindowsPath? path) =>
      _withDatabase((db) {
        final name = switch (key) {
          InfrastructurePath.destination ||
          InfrastructurePath.engineDirectory => key.name,
          _ => 'engine.${key.name}',
        };
        if (path == null) {
          db.connection.execute('DELETE FROM settings WHERE key = ?', [name]);
        } else {
          db.connection.execute(
            '''
            INSERT INTO settings(key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value=excluded.value
          ''',
            [name, path.value],
          );
        }
      });
}
