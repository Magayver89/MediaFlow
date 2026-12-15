import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as p;
import '../../core/windows_path.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/execution/queue_limits.dart';
import '../../domain/settings/desktop_preference.dart';
import '../../services/infrastructure/managed_bundle.dart';
import '../../services/infrastructure/official_releases.dart';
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
  Future<InfrastructureSettings> load() async {
    final snapshot = await _withDatabase(
      (db) => db.transaction(() {
        final manual = _manualSettings(db);
        final selected = db.connection.select(
          'SELECT component,active FROM managed_components',
        );
        return (
          manual,
          {
            for (final row in selected)
              UpdateComponent.values.byName(row['component'] as String):
                  row['active'] as String,
          },
        );
      }),
    );
    return verifyManagedSettings(location, snapshot.$1, snapshot.$2);
  }

  Future<InfrastructureSettings> loadManual() => _withDatabase(_manualSettings);

  static InfrastructureSettings _manualSettings(MediaDatabase db) {
    final rows = db.connection.select('SELECT key, value FROM settings');
    return InfrastructureSettings({
      for (final row in rows)
        InfrastructurePath.values.byName(
          (row['key'] as String).replaceFirst('engine.', ''),
        ): WindowsPath.parse(
          row['value'] as String,
        ),
    });
  }

  static String _pathKey(InfrastructurePath path) => switch (path) {
    InfrastructurePath.destination ||
    InfrastructurePath.engineDirectory => path.name,
    _ => 'engine.${path.name}',
  };

  Future<Set<DesktopPreference>> loadDesktopPreferences() =>
      _withDatabase((db) {
        final keys = db.connection
            .select('SELECT key FROM desktop_preferences WHERE enabled=1')
            .map((row) => row['key'])
            .toSet();
        return {
          for (final option in DesktopPreference.values)
            if (keys.contains(option.key)) option,
        };
      });

  Future<void> saveDesktopPreference(DesktopPreference option, bool enabled) =>
      _withDatabase((db) {
        db.connection.execute(
          '''
          INSERT INTO desktop_preferences(key,enabled) VALUES (?,?)
          ON CONFLICT(key) DO UPDATE SET enabled=excluded.enabled
          ''',
          [option.key, enabled ? 1 : 0],
        );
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

  Future<QueueLimits> loadQueueLimits() => _withDatabase((db) {
    final row = db.connection
        .select(
          'SELECT download_limit,processing_limit FROM queue_settings WHERE id=1',
        )
        .singleOrNull;
    return QueueLimits.read(row?['download_limit'], row?['processing_limit']);
  });

  Future<void> saveQueueLimits(QueueLimits limits) => _withDatabase((db) {
    db.connection.execute(
      '''
      INSERT INTO queue_settings VALUES (1,?,?)
      ON CONFLICT(id) DO UPDATE SET download_limit=excluded.download_limit,
        processing_limit=excluded.processing_limit
    ''',
      [limits.downloads, limits.processing],
    );
  });

  @override
  Future<void> setPath(InfrastructurePath key, WindowsPath? path) =>
      _withDatabase((db) {
        final name = _pathKey(key);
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
