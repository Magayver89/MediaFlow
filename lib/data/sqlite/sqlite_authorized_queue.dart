import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../../domain/execution/authorized_queue.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/execution/execution.dart';
import 'media_database.dart';

final class SqliteAuthorizedQueue implements AuthorizedQueue {
  const SqliteAuthorizedQueue(this.path);
  final String path;

  Future<T> _use<T>(T Function(Database) change) {
    final location = path;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(location));
      try {
        return db.transaction(() => change(db.connection));
      } finally {
        db.close();
      }
    });
  }

  @override
  Future<List<AuthorizedBatch>> pendingBatches() => _use(
    (db) => [
      for (final row in db.select(
        "SELECT * FROM authorized_batches WHERE state<>'completed' ORDER BY id",
      ))
        if (_batch(db, row) case final batch when batch.pending.isNotEmpty)
          batch,
    ],
  );

  @override
  Future<AuthorizedBatch> authorize(
    List<int> ids,
    bool keepOriginal,
    ConversionPreferences conversion,
  ) => _use((db) {
    db.execute(
      "INSERT INTO authorized_batches(authorized_at,keep_original,conversion_preferences,state) VALUES (?,?,?,'paused')",
      [
        DateTime.now().millisecondsSinceEpoch,
        keepOriginal ? 1 : 0,
        conversion.encode(),
      ],
    );
    final id = db.lastInsertRowId;
    final insert = db.prepare('''
      INSERT INTO authorized_batch_jobs(batch_id,position,job_id)
      SELECT ?,?,j.id FROM jobs j JOIN planned_jobs p ON p.job_id=j.id
      WHERE j.id=? AND j.status='queued' AND NOT EXISTS
        (SELECT 1 FROM authorized_batch_jobs q WHERE q.job_id=j.id)
    ''');
    try {
      for (final (index, job) in ids.toSet().indexed) {
        insert.execute([id, index + 1, job]);
        if (db.updatedRows != 1) {
          throw const ExecutionFailure(ExecutionIssue.unavailableTask);
        }
      }
    } finally {
      insert.close();
    }
    return _batch(
      db,
      db.select('SELECT * FROM authorized_batches WHERE id=?', [id]).single,
    );
  });

  @override
  Future<void> begin(int id) => _use((db) {
    // A execução chama este método sob a exclusividade do arquivo de bloqueio.
    // Uma tentativa com publicação incerta exige intervenção antes de retomar.
    if (db
        .select(
          '''
      SELECT 1 FROM authorized_batch_jobs q JOIN job_attempts a ON a.job_id=q.job_id
      JOIN execution_runs r ON r.attempt_id=a.id
      WHERE q.batch_id=? AND r.intent IS NOT NULL AND r.stage<>'done'
      ''',
          [id],
        )
        .isNotEmpty) {
      throw const ExecutionFailure(ExecutionIssue.uncertain);
    }
    db.execute(
      "UPDATE authorized_batches SET state='running',issue=NULL WHERE id=?",
      [id],
    );
  });

  @override
  Future<void> consumed(int batch, int job, ExecutionStage outcome) => _use((
    db,
  ) {
    db.execute(
      'UPDATE authorized_batch_jobs SET outcome=? WHERE batch_id=? AND job_id=?',
      [outcome.name, batch, job],
    );
  });

  @override
  Future<void> pause(int id, ExecutionIssue? issue) => _use((db) {
    db.execute(
      '''
      UPDATE authorized_batches
      SET state=CASE WHEN EXISTS (
        SELECT 1 FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
        WHERE q.batch_id=authorized_batches.id AND q.outcome IS NULL AND j.status='queued'
      ) THEN 'paused' ELSE 'completed' END, issue=?
      WHERE id=?
    ''',
      [issue?.name, id],
    );
  });
}

AuthorizedBatch _batch(Database db, Row row) {
  final id = row['id'] as int;
  return (
    id: id,
    pending: [
      for (final job in db.select(
        '''
        SELECT j.id FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
        WHERE q.batch_id=? AND q.outcome IS NULL AND j.status='queued'
        AND NOT EXISTS (SELECT 1 FROM job_attempts a WHERE a.job_id=j.id AND a.ended_at IS NULL)
        ORDER BY q.position
      ''',
        [id],
      ))
        job['id'] as int,
    ],
    keepOriginal: row['keep_original'] == 1,
    conversion: ConversionPreferences.decode(row['conversion_preferences']),
    issue: switch (row['issue']) {
      final String issue => ExecutionIssue.values.byName(issue),
      _ => row['state'] == 'running' ? ExecutionIssue.interrupted : null,
    },
  );
}
