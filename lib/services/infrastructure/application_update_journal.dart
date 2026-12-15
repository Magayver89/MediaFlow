import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'application_bundle.dart';
import 'official_releases.dart';
import 'windows_reference_vault.dart';

enum ApplicationUpdatePhase {
  idle,
  preparing,
  validated,
  waiting,
  health,
  opening,
  openingFailed,
  confirmed,
  rolledBack,
  recovery,
}

typedef ApplicationUpdateRecord = ({
  ApplicationUpdatePhase phase,
  ApplicationBundle? active,
  ApplicationBundle? previous,
  ApplicationBundle? candidate,
  bool rollback,
});
typedef ApplicationActivation = ({
  String challengeHash,
  String version,
  int schema,
});
typedef ApplicationStagingEntry = ({
  String name,
  String identity,
  bool directory,
});
typedef ApplicationStaging = ({
  String folder,
  String identity,
  List<ApplicationStagingEntry> entries,
});

final class ApplicationUpdateJournal {
  ApplicationUpdateJournal(String database)
    : path = p.windows.join(
        p.windows.dirname(database),
        'application-update.db',
      );
  final String path;

  Future<T> _use<T>(T Function(Database) work) {
    final location = path;
    return Isolate.run(() {
      final db = sqlite3.open(location);
      try {
        db.execute('PRAGMA busy_timeout=3000; PRAGMA synchronous=FULL;');
        db.execute('''
          CREATE TABLE IF NOT EXISTS update_selection(
            id INTEGER PRIMARY KEY CHECK(id=1), phase TEXT NOT NULL,
            active TEXT, previous TEXT, candidate TEXT, rollback INTEGER NOT NULL
          ) STRICT;
          INSERT OR IGNORE INTO update_selection VALUES (1,'idle',NULL,NULL,NULL,0);
          CREATE TABLE IF NOT EXISTS application_activation(
            id INTEGER PRIMARY KEY CHECK(id=1), challenge_hash TEXT NOT NULL,
            version TEXT NOT NULL, schema_version INTEGER NOT NULL
          ) STRICT;
          CREATE TABLE IF NOT EXISTS application_staging(
            folder TEXT PRIMARY KEY, identity TEXT NOT NULL
          ) STRICT;
          CREATE TABLE IF NOT EXISTS application_staging_entries(
            folder TEXT NOT NULL, name TEXT NOT NULL, identity TEXT NOT NULL,
            directory INTEGER NOT NULL CHECK(directory IN (0,1)), PRIMARY KEY(folder,name)
          ) STRICT;
        ''');
        return work(db);
      } finally {
        db.close();
      }
    });
  }

  Future<ApplicationUpdateRecord?> read() async {
    if (!await File(path).exists()) return null;
    return _use(_selection);
  }

  static ApplicationUpdateRecord _selection(Database db) {
    final row = db.select('SELECT * FROM update_selection WHERE id=1').single;
    return (
      phase: ApplicationUpdatePhase.values.byName(row['phase'] as String),
      active: _decode(row['active']),
      previous: _decode(row['previous']),
      candidate: _decode(row['candidate']),
      rollback: row['rollback'] == 1,
    );
  }

  Future<bool> pending() async => switch ((await read())?.phase) {
    ApplicationUpdatePhase.preparing ||
    ApplicationUpdatePhase.validated ||
    ApplicationUpdatePhase.waiting ||
    ApplicationUpdatePhase.health ||
    ApplicationUpdatePhase.opening ||
    ApplicationUpdatePhase.openingFailed => true,
    _ => false,
  };

  Future<
    ({ApplicationUpdateRecord selection, ApplicationActivation? activation})
  >
  operationalState() => _use(
    (db) => _transaction(
      db,
      () => (selection: _selection(db), activation: _activation(db)),
    ),
  );

  static ApplicationActivation? _activation(Database db) {
    final row = db.select('SELECT * FROM application_activation').singleOrNull;
    if (row == null) return null;
    return (
      challengeHash: row['challenge_hash'] as String,
      version: row['version'] as String,
      schema: row['schema_version'] as int,
    );
  }

  Future<void> beginOperational(ApplicationActivation activation) => _use(
    (db) => _transaction(db, () {
      _movePhase(
        db,
        ApplicationUpdatePhase.health,
        ApplicationUpdatePhase.opening,
      );
      db.execute(
        'INSERT OR REPLACE INTO application_activation VALUES (1,?,?,?)',
        [activation.challengeHash, activation.version, activation.schema],
      );
    }),
  );

  Future<void> finishOperational(ApplicationActivation activation) => _use(
    (db) => _transaction(db, () {
      final current = _selection(db);
      final candidate = current.candidate;
      if (current.phase != ApplicationUpdatePhase.opening ||
          candidate == null ||
          _activation(db) != activation) {
        throw const UpdateFailure(UpdateProblem.pending);
      }
      final previous = [
        current.active,
        current.previous,
      ].where((bundle) => bundle != null && bundle != candidate).firstOrNull;
      _change(db, ApplicationUpdatePhase.opening, (
        phase: current.rollback
            ? ApplicationUpdatePhase.rolledBack
            : ApplicationUpdatePhase.confirmed,
        active: candidate,
        previous: previous,
        candidate: null,
        rollback: false,
      ));
    }),
  );

  Future<void> abandonOperational() => _use(
    (db) => _transaction(db, () {
      _movePhase(
        db,
        ApplicationUpdatePhase.opening,
        ApplicationUpdatePhase.openingFailed,
      );
      db.execute('DELETE FROM application_activation');
    }),
  );

  static void _movePhase(
    Database db,
    ApplicationUpdatePhase expected,
    ApplicationUpdatePhase next,
  ) {
    db.execute('UPDATE update_selection SET phase=? WHERE id=1 AND phase=?', [
      next.name,
      expected.name,
    ]);
    if (db.updatedRows != 1) throw const UpdateFailure(UpdateProblem.pending);
  }

  static T _transaction<T>(Database db, T Function() action) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
  }

  Future<void> registerStage(String folder, String identity) => _use(
    (db) => db.execute('INSERT INTO application_staging VALUES (?,?)', [
      folder,
      identity,
    ]),
  );

  Future<bool> hasStaging() async =>
      await File(path).exists() &&
      await _use(
        (db) =>
            db.select('SELECT 1 FROM application_staging LIMIT 1').isNotEmpty,
      );

  Future<void> registerEntry(
    String folder,
    String name,
    String identity, {
    bool directory = false,
  }) => _use(
    (db) => db.execute(
      'INSERT INTO application_staging_entries VALUES (?,?,?,?)',
      [folder, name, identity, directory ? 1 : 0],
    ),
  );

  Future<List<ApplicationStaging>> unfinishedStaging() => _use(
    (db) => [
      for (final stage in db.select(
        'SELECT * FROM application_staging ORDER BY folder',
      ))
        (
          folder: stage['folder'] as String,
          identity: stage['identity'] as String,
          entries: [
            for (final item in db.select(
              'SELECT * FROM application_staging_entries WHERE folder=? ORDER BY length(name) DESC',
              [stage['folder']],
            ))
              (
                name: item['name'] as String,
                identity: item['identity'] as String,
                directory: item['directory'] == 1,
              ),
          ],
        ),
    ],
  );

  Future<void> forgetStage(String folder) => _use((db) {
    db.execute('BEGIN IMMEDIATE');
    try {
      db.execute('DELETE FROM application_staging_entries WHERE folder=?', [
        folder,
      ]);
      db.execute('DELETE FROM application_staging WHERE folder=?', [folder]);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  });

  Future<void> change(
    ApplicationUpdatePhase expected,
    ApplicationUpdateRecord next,
  ) => _use((db) => _change(db, expected, next));

  static void _change(
    Database db,
    ApplicationUpdatePhase expected,
    ApplicationUpdateRecord next,
  ) {
    db.execute(
      'UPDATE update_selection SET phase=?,active=?,previous=?,candidate=?,rollback=? WHERE id=1 AND phase=?',
      [
        next.phase.name,
        _encode(next.active),
        _encode(next.previous),
        _encode(next.candidate),
        next.rollback ? 1 : 0,
        expected.name,
      ],
    );
    if (db.updatedRows != 1) throw const UpdateFailure(UpdateProblem.pending);
  }

  static String? _encode(ApplicationBundle? bundle) => bundle == null
      ? null
      : base64Encode(
          const WindowsReferenceVault().protect(
            jsonEncode({
              'directory': bundle.directory,
              'identity': bundle.identity,
              'manifestSha256': bundle.manifestSha256,
            }),
          ),
        );

  static ApplicationBundle? _decode(Object? value) {
    if (value == null) return null;
    final doc =
        jsonDecode(
              const WindowsReferenceVault().reveal(
                base64Decode(value as String),
              ),
            )
            as Map<String, dynamic>;
    return (
      directory: doc['directory'] as String,
      identity: doc['identity'] as String,
      manifestSha256: doc['manifestSha256'] as String,
    );
  }
}
