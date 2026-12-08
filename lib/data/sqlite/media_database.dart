import 'dart:io';
import 'package:sqlite3/sqlite3.dart';
import 'schema.dart';

enum DatabaseProblem { corrupt, busy, incompatible, unavailable }

final class DatabaseFailure implements Exception {
  const DatabaseFailure(this.problem);
  final DatabaseProblem problem;
}

final class MediaDatabase {
  MediaDatabase._(this.connection);

  static const _applicationId = 0x4d464c57;
  final Database connection;

  static MediaDatabase open(
    File file, {
    List<Migration> migrations = initialMigrations,
  }) {
    Database? db;
    try {
      file.parent.createSync(recursive: true);
      db = sqlite3.open(file.path);
      db.execute('PRAGMA busy_timeout = 3000');
      db.execute('PRAGMA foreign_keys = ON');
      if (db.select('PRAGMA quick_check(1)').single.values.single != 'ok') {
        throw const DatabaseFailure(DatabaseProblem.corrupt);
      }
      final store = MediaDatabase._(db);
      store._migrate(migrations);
      if (db.select('PRAGMA journal_mode = WAL').single.values.single !=
          'wal') {
        throw const DatabaseFailure(DatabaseProblem.unavailable);
      }
      return store;
    } on SqliteException catch (error) {
      db?.close();
      throw DatabaseFailure(switch (error.resultCode) {
        5 || 6 => DatabaseProblem.busy,
        11 || 26 => DatabaseProblem.corrupt,
        _ => DatabaseProblem.unavailable,
      });
    } on FileSystemException {
      db?.close();
      throw const DatabaseFailure(DatabaseProblem.unavailable);
    } catch (_) {
      db?.close();
      rethrow;
    }
  }

  ({String sqliteVersion, int schemaVersion}) get versions => (
    sqliteVersion:
        connection.select('SELECT sqlite_version()').single.values.single
            as String,
    schemaVersion: _pragma('user_version'),
  );

  int _pragma(String name) =>
      connection.select('PRAGMA $name').single.values.single as int;

  T transaction<T>(T Function() action) {
    connection.execute('BEGIN IMMEDIATE');
    try {
      final value = action();
      if (value is Future) {
        throw StateError('Use uma transação SQLite síncrona.');
      }
      connection.execute('COMMIT');
      return value;
    } catch (_) {
      if (!connection.autocommit) connection.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() => connection.close();

  void _migrate(List<Migration> migrations) {
    transaction(() {
      final version = _pragma('user_version');
      final identity = _pragma('application_id');
      if (version < 0 ||
          version > migrations.length ||
          (identity != 0 && identity != _applicationId) ||
          (version != 0 && identity != _applicationId)) {
        throw const DatabaseFailure(DatabaseProblem.incompatible);
      }
      if (version == 0) {
        if (connection
            .select(
              "SELECT name FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%'",
            )
            .isNotEmpty) {
          throw const DatabaseFailure(DatabaseProblem.incompatible);
        }
        connection.execute('PRAGMA application_id = $_applicationId');
        connection.execute('''
          CREATE TABLE schema_migrations (
            version INTEGER PRIMARY KEY CHECK (version > 0),
            name TEXT NOT NULL UNIQUE, applied_at INTEGER NOT NULL
          ) STRICT
        ''');
      } else {
        final applied = connection.select(
          'SELECT version, name FROM schema_migrations ORDER BY version',
        );
        if (applied.length != version) {
          throw const DatabaseFailure(DatabaseProblem.incompatible);
        }
        for (var i = 0; i < applied.length; i++) {
          if (applied[i]['version'] != migrations[i].version ||
              applied[i]['name'] != migrations[i].name) {
            throw const DatabaseFailure(DatabaseProblem.incompatible);
          }
        }
      }
      for (var index = version; index < migrations.length; index++) {
        final migration = migrations[index];
        final nextVersion = migration.version;
        if (nextVersion != index + 1) {
          throw const DatabaseFailure(DatabaseProblem.incompatible);
        }
        connection.execute(migration.sql);
        connection.execute(
          'INSERT INTO schema_migrations(version, name, applied_at) VALUES (?, ?, ?)',
          [nextVersion, migration.name, DateTime.now().millisecondsSinceEpoch],
        );
        connection.execute('PRAGMA user_version = $nextVersion');
      }
    });
  }
}
