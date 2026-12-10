import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;
import '../../core/windows_path.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../domain/execution/conversion_preferences.dart';
import 'media_database.dart';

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
  Future<DatabaseStatus>? _opening;

  Future<DatabaseStatus> initialize() =>
      _opening ??= _openStatus().whenComplete(() {
        _opening = null;
      });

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

  Future<DatabaseStatus> _openStatus() async {
    try {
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

  Future<ConversionPreferences> loadConversion() => _withDatabase(
    (db) => ConversionPreferences.decode(
      db.connection
          .select('SELECT preferences FROM conversion_settings WHERE id=1')
          .singleOrNull?['preferences'],
    ),
  );

  Future<void> saveConversion(ConversionPreferences preferences) =>
      _withDatabase((db) {
        db.connection.execute(
          '''
      INSERT INTO conversion_settings(id,preferences) VALUES (1,?)
      ON CONFLICT(id) DO UPDATE SET preferences=excluded.preferences
    ''',
          [preferences.encode()],
        );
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
