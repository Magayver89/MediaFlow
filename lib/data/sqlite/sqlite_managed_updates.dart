import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../services/infrastructure/official_releases.dart';
import 'media_database.dart';

typedef ManagedSelection = ({String? active, String? previous});

final class SqliteManagedUpdates {
  const SqliteManagedUpdates(this.path);
  final String path;

  Future<T> _use<T>(T Function(MediaDatabase) work) {
    final location = path;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(location));
      try {
        return work(db);
      } finally {
        db.close();
      }
    });
  }

  Future<ManagedSelection> selection(UpdateComponent component) => _use((db) {
    final result = db.connection.select(
      'SELECT active,previous FROM managed_components WHERE component=?',
      [component.name],
    ).singleOrNull;
    return (
      active: result?['active'] as String?,
      previous: result?['previous'] as String?,
    );
  });

  Future<int> stage(OfficialRelease release, String intent) => _use((db) {
    final sql = db.connection;
    sql.execute(
      'INSERT INTO update_history(component,version,state,proof,recorded_at) VALUES (?,?,?,?,?)',
      [
        release.component.name,
        release.version,
        'staged',
        intent,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    return sql.lastInsertRowId;
  });

  Future<void> activate(
    UpdateComponent component,
    int intent,
    String proof,
    ManagedSelection expected, {
    String? original,
  }) => _use(
    (db) => db.transaction(() {
      final sql = db.connection;
      final current = sql.select(
        'SELECT active,previous FROM managed_components WHERE component=?',
        [component.name],
      ).singleOrNull;
      if (current?['active'] != expected.active ||
          current?['previous'] != expected.previous) {
        throw const UpdateFailure(UpdateProblem.pending);
      }
      if (original != null && expected.active == null) {
        _assertOriginalSettings(db, original);
        sql.execute(
          '''INSERT INTO original_engine_configuration VALUES (?,?)
          ON CONFLICT(component) DO UPDATE SET proof=excluded.proof''',
          [component.name, original],
        );
      }
      sql.execute(
        "UPDATE update_history SET state='activated',proof=? WHERE id=? AND state='staged' AND component=?",
        [proof, intent, component.name],
      );
      if (sql.updatedRows != 1) {
        throw const UpdateFailure(UpdateProblem.pending);
      }
      sql.execute(
        '''
      INSERT INTO managed_components(component,active,previous) VALUES (?,?,?)
      ON CONFLICT(component) DO UPDATE SET active=excluded.active,previous=excluded.previous
    ''',
        [component.name, proof, expected.active],
      );
    }),
  );

  Future<String?> original(UpdateComponent component) => _use(
    (db) =>
        db.connection.select(
              'SELECT proof FROM original_engine_configuration WHERE component=?',
              [component.name],
            ).singleOrNull?['proof']
            as String?,
  );

  Future<void> restoreOriginal(
    UpdateComponent component,
    String expectedActive,
    String original,
  ) => _use(
    (db) => db.transaction(() {
      final sql = db.connection;
      _assertOriginalSettings(db, original);
      if (sql.select(
            'SELECT proof FROM original_engine_configuration WHERE component=?',
            [component.name],
          ).singleOrNull?['proof'] !=
          original) {
        throw const UpdateFailure(UpdateProblem.pending);
      }
      sql.execute(
        'DELETE FROM managed_components WHERE component=? AND active=?',
        [component.name, expectedActive],
      );
      if (sql.updatedRows != 1) {
        throw const UpdateFailure(UpdateProblem.pending);
      }
      sql.execute(
        "INSERT INTO update_history(component,version,state,proof,recorded_at) VALUES (?,'manual','reverted',?,?)",
        [component.name, original, DateTime.now().millisecondsSinceEpoch],
      );
      sql.execute(
        'DELETE FROM original_engine_configuration WHERE component=?',
        [component.name],
      );
    }),
  );

  static void _assertOriginalSettings(MediaDatabase db, String proof) {
    final configuration =
        (jsonDecode(proof) as Map<String, dynamic>)['configuration']
            as Map<String, dynamic>;
    for (final entry in configuration.entries) {
      if (db.connection.select('SELECT value FROM settings WHERE key=?', [
            entry.key,
          ]).singleOrNull?['value'] !=
          entry.value) {
        throw const UpdateFailure(UpdateProblem.originalChanged);
      }
    }
  }

  Future<void> rollback(
    UpdateComponent component,
    String version,
    ManagedSelection expected,
  ) => _use(
    (db) => db.transaction(() {
      final sql = db.connection;
      sql.execute(
        'UPDATE managed_components SET active=previous,previous=active WHERE component=? AND active=? AND previous=?',
        [component.name, expected.active, expected.previous],
      );
      if (sql.updatedRows != 1) {
        throw const UpdateFailure(UpdateProblem.pending);
      }
      sql.execute(
        'INSERT INTO update_history(component,version,state,proof,recorded_at) VALUES (?,?,?,?,?)',
        [
          component.name,
          version,
          'reverted',
          expected.previous,
          DateTime.now().millisecondsSinceEpoch,
        ],
      );
    }),
  );

  // A seleção ativa muda na mesma transação que avança a intenção. Uma
  // intenção interrompida nunca autoriza a execução do candidato.
  Future<void> finishInterrupted({int? intent}) => _use(
    (db) => db.connection.execute(
      "UPDATE update_history SET state='interrupted' WHERE state='staged' AND (? IS NULL OR id=?)",
      [intent, intent],
    ),
  );

  Future<void> recordStagingFile(int intent, String name, String identity) =>
      _use(
        (db) => db.connection.execute(
          'INSERT INTO update_staging_files VALUES (?,?,?)',
          [intent, name, identity],
        ),
      );

  Future<
    List<({int id, String proof, bool interrupted, Map<String, String> files})>
  >
  interruptedStaging() => _use((db) {
    final sql = db.connection;
    return [
      for (final row in sql.select("""
        SELECT h.id,h.proof,h.state FROM update_history h
        WHERE h.state IN ('interrupted','activated')
        AND EXISTS (SELECT 1 FROM update_staging_files f WHERE f.intent_id=h.id
          AND (h.state='interrupted' OR f.name IN ('package.bin','upstream.gpg','checksums.txt','checksums.sig')))
        ORDER BY h.id
      """))
        (
          id: row['id'] as int,
          proof: row['proof'] as String,
          interrupted: row['state'] == 'interrupted',
          files: {
            for (final file in sql.select(
              '''SELECT name,identity FROM update_staging_files WHERE intent_id=?
              AND (?='interrupted' OR name IN ('package.bin','upstream.gpg','checksums.txt','checksums.sig'))''',
              [row['id'], row['state']],
            ))
              file['name'] as String: file['identity'] as String,
          },
        ),
    ];
  });

  Future<void> forgetStagingFile(
    int intent,
    String name,
    String identity,
  ) => _use(
    (db) => db.connection.execute(
      'DELETE FROM update_staging_files WHERE intent_id=? AND name=? AND identity=?',
      [intent, name, identity],
    ),
  );
}
