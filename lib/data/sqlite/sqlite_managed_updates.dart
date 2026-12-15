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
    ManagedSelection expected,
  ) => _use(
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
}
