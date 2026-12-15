import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../../domain/execution/authorized_queue.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/execution/execution.dart';
import '../../domain/execution/queue_limits.dart';
import 'media_database.dart';

typedef DesktopBatchOutcome = ({
  int event,
  bool completed,
  int total,
  int succeeded,
  int failures,
  int completedPlaylists,
  ExecutionIssue? issue,
});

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
    ConversionPreferences conversion, {
    QueueLimits configured = const QueueLimits(),
    QueueLimits effective = const QueueLimits(),
  }) => _use(
    (db) => authorizeInTransaction(
      db,
      ids,
      keepOriginal,
      conversion,
      configured: configured,
      effective: effective,
    ),
  );

  static AuthorizedBatch authorizeInTransaction(
    Database db,
    List<int> ids,
    bool keepOriginal,
    ConversionPreferences conversion, {
    required QueueLimits configured,
    required QueueLimits effective,
  }) {
    final jobSettings = db.select(
      '''
      SELECT authorized_conversion FROM planned_jobs WHERE job_id IN (SELECT value FROM json_each(?))
    ''',
      [jsonEncode(ids)],
    );
    final allCpu = jobSettings.every(
      (row) =>
          (row['authorized_conversion'] == null
                  ? conversion
                  : ConversionPreferences.decode(row['authorized_conversion']))
              .encoder ==
          VideoEncoder.cpu,
    );
    db.execute(
      '''
      INSERT INTO authorized_batches(authorized_at,keep_original,
        conversion_preferences,state,download_limit,processing_limit,effective_processing,access_revision)
      VALUES (?,?,?,'paused',?,?,?,(SELECT revision FROM access_configuration WHERE id=1))
      ''',
      [
        DateTime.now().millisecondsSinceEpoch,
        keepOriginal ? 1 : 0,
        conversion.encode(),
        configured.downloads,
        configured.processing,
        allCpu ? effective.processing : 1,
      ],
    );
    final id = db.lastInsertRowId;
    final insert = db.prepare('''
      INSERT INTO authorized_batch_jobs(batch_id,position,job_id,playlist_id,occurrence)
      SELECT ?,?,j.id,j.playlist_id,j.position FROM jobs j JOIN planned_jobs p ON p.job_id=j.id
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
    _event(db, id, 'authorized');
    return _batch(
      db,
      db.select('SELECT * FROM authorized_batches WHERE id=?', [id]).single,
    );
  }

  @override
  Future<QueueOverview?> overview({int? id}) => _use((db) {
    final row = db.select(
      'SELECT * FROM authorized_batches WHERE ? IS NULL OR id=? ORDER BY id DESC LIMIT 1',
      [id, id],
    ).singleOrNull;
    if (row == null) return null;
    final batch = row['id'] as int;
    return (
      id: batch,
      groups: _groups(db, batch),
      configured: QueueLimits.read(
        row['download_limit'],
        row['processing_limit'],
      ),
      effective: QueueLimits.read(
        row['download_limit'],
        row['effective_processing'],
      ),
      retryNotBefore: _blockedUntil(db),
    );
  });

  @override
  Future<List<QueueGroup>> latestGroups() => _use((db) => _groups(db, null));

  Future<int> desktopEventCursor() => _use(
    (db) =>
        db
                .select(
                  'SELECT coalesce(max(id),0) FROM authorized_queue_events',
                )
                .single
                .values
                .single
            as int,
  );

  Future<DesktopBatchOutcome?> desktopOutcome(int batch, int after) =>
      _use((db) {
        final ending = db
            .select(
              '''
        SELECT e.id, b.state, e.issue FROM authorized_queue_events e
        JOIN authorized_batches b ON b.id=e.batch_id
        WHERE e.batch_id=? AND e.id>? AND e.event IN ('drained','suspended')
          AND e.id=(SELECT max(latest.id) FROM authorized_queue_events latest
            WHERE latest.batch_id=e.batch_id)
        ORDER BY e.id DESC LIMIT 1
        ''',
              [batch, after],
            )
            .singleOrNull;
        if (ending == null) return null;
        final counts = db
            .select(
              '''
        SELECT count(*) AS total,
          count(*) FILTER (WHERE outcome='done') AS succeeded,
          count(*) FILTER (WHERE outcome IN ('failed','blocked')) AS failures
        FROM authorized_batch_jobs WHERE batch_id=?
        ''',
              [batch],
            )
            .single;
        final groups = db.select(
          '''
        SELECT playlist_id FROM authorized_batch_jobs
        WHERE batch_id=? AND playlist_id IS NOT NULL
        GROUP BY playlist_id HAVING count(*)=count(*) FILTER (WHERE outcome='done')
        AND EXISTS (
          SELECT 1 FROM authorized_queue_events e
          JOIN authorized_batch_jobs recent
            ON recent.job_id=e.job_id AND recent.batch_id=e.batch_id
          WHERE e.batch_id=? AND e.id>? AND e.id<=? AND e.event='done'
            AND recent.playlist_id=authorized_batch_jobs.playlist_id
        )
        ''',
          [batch, batch, after, ending['id']],
        );
        return (
          event: ending['id'] as int,
          completed: ending['state'] == 'completed',
          issue: ExecutionIssue.values
              .where((issue) => issue.name == ending['issue'])
              .firstOrNull,
          total: counts['total'] as int,
          succeeded: counts['succeeded'] as int,
          failures: counts['failures'] as int,
          completedPlaylists: groups.length,
        );
      });

  Future<List<QueueHistoryEvent>> history({int? job}) => _use(
    (db) => [
      for (final row in db.select(
        '''
      SELECT e.batch_id,e.event,e.issue,e.recorded_at,q.position,v.title,p.title AS playlist,
        a.number AS attempt, plan.reuse_path IS NOT NULL OR retry.attempt_id IS NOT NULL AS reused,
        (SELECT en.encoder FROM execution_encoders en WHERE en.attempt_id=a.id
          ORDER BY en.sequence DESC LIMIT 1) AS encoder
      FROM authorized_queue_events e
      LEFT JOIN authorized_batch_jobs q ON q.batch_id=e.batch_id AND q.job_id=e.job_id
      LEFT JOIN jobs j ON j.id=e.job_id
      LEFT JOIN videos v ON v.youtube_id=j.youtube_id
      LEFT JOIN playlists p ON p.playlist_id=q.playlist_id
      LEFT JOIN planned_jobs plan ON plan.job_id=j.id
      LEFT JOIN job_attempts a ON a.id=(SELECT max(prior.id) FROM job_attempts prior
        WHERE prior.job_id=e.job_id AND prior.started_at<=e.recorded_at)
      LEFT JOIN execution_retries retry ON retry.attempt_id=a.id
      WHERE ? IS NULL OR e.job_id=? OR (e.job_id IS NULL AND e.batch_id IN (
        SELECT batch_id FROM authorized_batch_jobs WHERE job_id=?
      )) ORDER BY e.id DESC LIMIT 1000
    ''',
        [job, job, job],
      ))
        (
          batch: row['batch_id'] as int,
          position: row['position'] as int?,
          attempt: row['attempt'] as int?,
          encoder: row['encoder'] as String?,
          reusedOrigin: row['reused'] == 1,
          title: row['title'] as String?,
          playlist: row['playlist'] as String?,
          event: row['event'] as String,
          issue: ExecutionIssue.values
              .where((issue) => issue.name == row['issue'])
              .firstOrNull,
          recordedAt: row['recorded_at'] as int,
        ),
    ],
  );

  @override
  Future<int?> retrySource(int job) => _use(
    (db) =>
        db
                .select(
                  '''
      SELECT attempt.id FROM job_attempts attempt
      JOIN execution_runs run ON run.attempt_id=attempt.id
      LEFT JOIN execution_retries lineage ON lineage.attempt_id=attempt.id
      JOIN execution_sources proof ON proof.attempt_id=coalesce(lineage.source_attempt_id,attempt.id)
      WHERE attempt.job_id=? AND attempt.id=(SELECT max(id) FROM job_attempts WHERE job_id=?)
      AND attempt.ended_at IS NOT NULL AND attempt.status IN ('cancelled','failed')
      AND run.intent IS NULL
      AND coalesce(run.issue,'') NOT IN ('preservedSource','changed','conflict','database','uncertain')
    ''',
                  [job, job],
                )
                .singleOrNull?['id']
            as int?,
  );

  @override
  Future<int?> releaseItem(int job) => _use((db) {
    final member = db
        .select(
          '''
      SELECT q.batch_id,j.status FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
      WHERE q.job_id=? AND (q.item_paused=1 OR j.status IN ('failed','cancelled','unavailable'))
      AND NOT EXISTS (SELECT 1 FROM job_attempts WHERE job_id=j.id AND ended_at IS NULL)
      AND NOT EXISTS (
        SELECT 1 FROM job_attempts a JOIN execution_runs r ON r.attempt_id=a.id
        WHERE a.job_id=j.id AND r.intent IS NOT NULL AND r.stage<>'done'
      )
    ''',
          [job],
        )
        .singleOrNull;
    if (member == null) return null;
    final batch = member['batch_id'] as int;
    db.execute(
      "UPDATE jobs SET status='queued',updated_at=max(updated_at,?) WHERE id=?",
      [_now, job],
    );
    db.execute(
      'UPDATE authorized_batch_jobs SET outcome=NULL,item_paused=0,retries=0,interruption=NULL WHERE job_id=?',
      [job],
    );
    db.execute(
      "UPDATE authorized_batches SET state='paused' WHERE id=? AND state='completed'",
      [batch],
    );
    _event(db, batch, 'itemResumed', job: job);
    return batch;
  });

  @override
  Future<void> cancelPending(int job) => _use((db) {
    final member = db
        .select(
          '''
      SELECT q.batch_id FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
      WHERE q.job_id=? AND q.outcome IS NULL AND j.status IN ('queued','paused')
      AND NOT EXISTS (
        SELECT 1 FROM job_attempts a LEFT JOIN execution_runs r ON r.attempt_id=a.id
        WHERE a.job_id=j.id AND (a.ended_at IS NULL OR (r.intent IS NOT NULL AND r.stage<>'done'))
      )
    ''',
          [job],
        )
        .singleOrNull;
    if (member == null) return;
    final batch = member['batch_id'] as int;
    db.execute(
      "UPDATE jobs SET status='cancelled',updated_at=max(updated_at,?) WHERE id=?",
      [_now, job],
    );
    db.execute(
      "UPDATE authorized_batch_jobs SET outcome='cancelled',item_paused=0,interruption=NULL WHERE job_id=?",
      [job],
    );
    _event(db, batch, 'cancelled', job: job);
  });

  @override
  Future<int?> reserveRetry(int batch, int job) => _use((db) {
    final member = db
        .select(
          '''
      UPDATE authorized_batch_jobs SET retries=retries+1
      WHERE batch_id=? AND job_id=? AND outcome IS NULL AND retries<3
      AND EXISTS (
        SELECT 1 FROM jobs j JOIN job_attempts a ON a.job_id=j.id
        JOIN execution_runs r ON r.attempt_id=a.id
        WHERE j.id=authorized_batch_jobs.job_id AND j.status='failed'
        AND a.id=(SELECT max(id) FROM job_attempts WHERE job_id=j.id)
        AND r.issue='transient' AND r.intent IS NULL
      )
      RETURNING retries
    ''',
          [batch, job],
        )
        .singleOrNull;
    if (member == null) return null;
    db.execute(
      "UPDATE jobs SET status='queued',updated_at=max(updated_at,?) WHERE id=?",
      [_now, job],
    );
    _event(
      db,
      batch,
      'transientRetry',
      job: job,
      issue: ExecutionIssue.transient,
    );
    return member['retries'] as int;
  });

  @override
  Future<void> blockUntil(int batch, DateTime time) => _use((db) {
    db.execute(
      '''
      UPDATE authorized_batches SET retry_not_before=max(coalesce(retry_not_before,0),?)
      WHERE id=?
    ''',
      [time.millisecondsSinceEpoch, batch],
    );
    _event(db, batch, 'providerBackoff', issue: ExecutionIssue.providerLimit);
  });

  @override
  Future<DateTime?> providerBlockedUntil() => _use(_blockedUntil);

  Future<void> noteProviderLimit(DateTime deadline) => _use((db) {
    db.execute(
      '''
      INSERT INTO provider_limits VALUES ('youtube',?)
      ON CONFLICT(provider) DO UPDATE SET retry_not_before=
        max(provider_limits.retry_not_before,excluded.retry_not_before)
    ''',
      [deadline.millisecondsSinceEpoch],
    );
  });

  @override
  Future<void> holdItem(
    int batch,
    int job, {
    required bool individual,
  }) => _use((db) {
    db.execute(
      '''
      UPDATE jobs SET status=?,updated_at=max(updated_at,?) WHERE id=?
      AND status IN ('queued','cancelled')
      AND EXISTS (SELECT 1 FROM authorized_batch_jobs WHERE job_id=? AND batch_id=?)
      AND NOT EXISTS (SELECT 1 FROM job_attempts WHERE job_id=? AND ended_at IS NULL)
    ''',
      [individual ? 'paused' : 'queued', _now, job, job, batch, job],
    );
    if (db.updatedRows != 1) return;
    db.execute(
      'UPDATE authorized_batch_jobs SET outcome=NULL,item_paused=?,interruption=NULL WHERE job_id=? AND batch_id=?',
      [individual ? 1 : 0, job, batch],
    );
    _event(db, batch, individual ? 'itemPaused' : 'itemInterrupted', job: job);
  });

  @override
  Future<void> markInterruption(int batch, int job, QueueInterruption action) =>
      _use((db) {
        db.execute(
          '''
      UPDATE authorized_batch_jobs SET interruption=? WHERE batch_id=? AND job_id=?
      AND outcome IS NULL AND coalesce(interruption,'')<>'cancelled'
    ''',
          [action.name, batch, job],
        );
        if (db.updatedRows == 1) {
          _event(db, batch, 'requested_${action.name}', job: job);
        }
      });

  @override
  Future<void> recoverAttempts() => _use((db) {
    final dangling = db.select('''
      SELECT attempt.id,attempt.job_id,q.batch_id,run.intent,q.interruption
      FROM job_attempts attempt LEFT JOIN authorized_batch_jobs q ON q.job_id=attempt.job_id
      JOIN execution_runs run ON run.attempt_id=attempt.id
      WHERE attempt.ended_at IS NULL AND
        (q.job_id IS NOT NULL OR (run.intent IS NOT NULL AND run.stage<>'done'))
    ''');
    for (final row in dangling) {
      final uncertain = row['intent'] != null;
      final reason = uncertain
          ? ExecutionIssue.uncertain
          : ExecutionIssue.interrupted;
      final stopped = row['interruption'] == 'cancelled';
      final individuallyPaused = row['interruption'] == 'paused';
      db.execute(
        'UPDATE job_attempts SET status=?,ended_at=max(started_at,?) WHERE id=?',
        [uncertain ? 'interrupted' : 'cancelled', _now, row['id']],
      );
      db.execute(
        'UPDATE execution_runs SET stage=?,issue=?,updated_at=? WHERE attempt_id=?',
        [uncertain ? 'blocked' : 'interrupted', reason.name, _now, row['id']],
      );
      db.execute(
        'UPDATE jobs SET status=?,updated_at=max(updated_at,?) WHERE id=?',
        [
          uncertain
              ? 'interrupted'
              : stopped
              ? 'cancelled'
              : individuallyPaused
              ? 'paused'
              : 'queued',
          _now,
          row['job_id'],
        ],
      );
      if (!uncertain) {
        db.execute(
          '''
          UPDATE authorized_batch_jobs SET outcome=?,item_paused=?,interruption=NULL
          WHERE job_id=? AND batch_id=?
        ''',
          [
            stopped ? 'cancelled' : null,
            individuallyPaused ? 1 : 0,
            row['job_id'],
            row['batch_id'],
          ],
        );
      }
      if (row['batch_id'] case final int batch) {
        _event(
          db,
          batch,
          'recovered',
          job: row['job_id'] as int,
          issue: reason,
        );
      }
    }
    final finished = db.select('''
      SELECT q.batch_id,q.job_id,q.interruption,j.status,r.stage
      FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
      JOIN job_attempts a ON a.job_id=j.id AND a.id=(SELECT max(id) FROM job_attempts WHERE job_id=j.id)
      JOIN execution_runs r ON r.attempt_id=a.id
      WHERE q.outcome IS NULL AND r.intent IS NULL
      AND j.status IN ('failed','cancelled','unavailable') AND a.ended_at IS NOT NULL
    ''');
    for (final row in finished) {
      final interrupted =
          row['status'] == 'cancelled' &&
          {'interrupted', 'paused'}.contains(row['interruption']);
      final paused = interrupted && row['interruption'] == 'paused';
      if (interrupted) {
        db.execute(
          'UPDATE jobs SET status=?,updated_at=max(updated_at,?) WHERE id=?',
          [paused ? 'paused' : 'queued', _now, row['job_id']],
        );
      }
      db.execute(
        '''
        UPDATE authorized_batch_jobs SET outcome=?,item_paused=?,interruption=NULL
        WHERE batch_id=? AND job_id=?
      ''',
        [
          interrupted ? null : row['stage'],
          paused ? 1 : 0,
          row['batch_id'],
          row['job_id'],
        ],
      );
    }
    final interruptedBeforeClaim = db.select('''
      SELECT q.job_id,q.batch_id,q.interruption
      FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
      WHERE q.outcome IS NULL AND q.interruption IS NOT NULL AND j.status IN ('queued','paused')
      AND NOT EXISTS (
        SELECT 1 FROM job_attempts a LEFT JOIN execution_runs r ON r.attempt_id=a.id
        WHERE a.job_id=j.id AND (a.ended_at IS NULL OR (r.intent IS NOT NULL AND r.stage<>'done'))
      )
    ''');
    for (final row in interruptedBeforeClaim) {
      final cancelled = row['interruption'] == 'cancelled';
      final paused = row['interruption'] == 'paused';
      final job = row['job_id'] as int;
      final batch = row['batch_id'] as int;
      db.execute(
        'UPDATE jobs SET status=?,updated_at=max(updated_at,?) WHERE id=?',
        [
          cancelled
              ? 'cancelled'
              : paused
              ? 'paused'
              : 'queued',
          _now,
          job,
        ],
      );
      db.execute(
        'UPDATE authorized_batch_jobs SET outcome=?,item_paused=?,interruption=NULL WHERE job_id=?',
        [cancelled ? 'cancelled' : null, paused ? 1 : 0, job],
      );
      _event(
        db,
        batch,
        'recovered',
        job: job,
        issue: ExecutionIssue.interrupted,
      );
    }
    db.execute('''
      UPDATE authorized_batch_jobs SET outcome='done',interruption=NULL WHERE outcome IS NULL
      AND EXISTS (
        SELECT 1 FROM jobs j JOIN artifacts a ON a.job_id=j.id
        JOIN artifact_attestations t ON t.artifact_id=a.id
        JOIN job_attempts attempt ON attempt.job_id=j.id
        JOIN execution_runs r ON r.attempt_id=attempt.id
        WHERE j.id=authorized_batch_jobs.job_id AND j.status='succeeded'
        AND attempt.status='succeeded' AND r.stage='done'
      )
    ''');
    db.execute('''
      UPDATE authorized_batches SET state='paused',
        issue=coalesce(issue,'interrupted')
      WHERE state='running'
    ''');
  });

  @override
  Future<void> assertPublicationsSettled() => _use(_assertPublicationsSettled);

  /// O lançador pode precisar verificar a trava de publicação de um banco
  /// mais novo sem abrir o esquema em modo de escrita ou executar migrações.
  static Future<void> assertPublicationsSettledReadOnly(String path) =>
      Isolate.run(() {
        final db = sqlite3.open(path, mode: OpenMode.readOnly);
        try {
          db.execute('PRAGMA busy_timeout=3000;');
          _assertPublicationsSettled(db);
        } finally {
          db.close();
        }
      });

  static void _assertPublicationsSettled(Database db) {
    if (db.select('''
      SELECT 1 FROM execution_runs WHERE intent IS NOT NULL AND stage<>'done'
      UNION ALL
      SELECT 1 FROM subtitle_attempts WHERE intent IS NOT NULL
      AND state IN ('pending','publishing','interrupted')
      LIMIT 1
    ''').isNotEmpty) {
      throw const ExecutionFailure(ExecutionIssue.uncertain);
    }
  }

  @override
  Future<void> begin(int id) => _use((db) {
    _assertPublicationsSettled(db);
    if (_blockedUntil(db) case final time?) {
      throw ExecutionFailure(ExecutionIssue.providerLimit, null, time);
    }
    db.execute(
      "UPDATE authorized_batches SET state='running',issue=NULL WHERE id=?",
      [id],
    );
    _event(db, id, 'started');
  });

  @override
  Future<void> consumed(
    int batch,
    int job,
    ExecutionStage outcome, {
    ExecutionIssue? issue,
  }) => _use((db) {
    db.execute(
      'UPDATE authorized_batch_jobs SET outcome=?,interruption=NULL WHERE batch_id=? AND job_id=?',
      [outcome.name, batch, job],
    );
    if (outcome == ExecutionStage.cancelled) {
      db.execute(
        "UPDATE jobs SET status='cancelled',updated_at=max(updated_at,?) WHERE id=? AND status IN ('queued','paused')",
        [_now, job],
      );
    }
    _event(db, batch, outcome.name, job: job, issue: issue);
  });

  @override
  Future<void> pause(int id, ExecutionIssue? issue) => _use((db) {
    db.execute(
      '''
      UPDATE authorized_batches
      SET state=CASE WHEN EXISTS (
        SELECT 1 FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
        WHERE q.batch_id=authorized_batches.id AND q.outcome IS NULL
          AND j.status IN ('queued','paused','interrupted')
      ) THEN 'paused' ELSE 'completed' END, issue=?
      WHERE id=?
    ''',
      [issue?.name, id],
    );
    _event(db, id, issue == null ? 'drained' : 'suspended', issue: issue);
  });
}

List<QueueGroup> _groups(Database db, int? id) => [
  for (final row in db.select(
    '''
    SELECT q.batch_id,q.playlist_id,p.title,count(*) AS total,json_group_array(q.job_id) AS jobs,
      count(*) FILTER (WHERE q.outcome='done') AS succeeded
    FROM authorized_batch_jobs q LEFT JOIN playlists p ON p.playlist_id=q.playlist_id
    WHERE (? IS NOT NULL AND q.batch_id=?)
      OR (? IS NULL AND q.batch_id=(
        SELECT max(new.batch_id) FROM authorized_batch_jobs new
        WHERE new.playlist_id IS q.playlist_id
      ))
    GROUP BY q.batch_id,q.playlist_id ORDER BY q.batch_id,q.playlist_id
  ''',
    [id, id, id],
  ))
    (
      batchId: row['batch_id'] as int,
      playlistId: row['playlist_id'] as String?,
      title: row['title'] as String?,
      total: row['total'] as int,
      succeeded: row['succeeded'] as int,
      jobs: (jsonDecode(row['jobs'] as String) as List).cast<int>().toSet(),
    ),
];

int get _now => DateTime.now().millisecondsSinceEpoch;

DateTime? _blockedUntil(Database db) {
  final deadline =
      db
              .select(
                '''
      SELECT max(retry_not_before) AS deadline FROM (
        SELECT retry_not_before FROM authorized_batches
        UNION ALL SELECT retry_not_before FROM provider_limits WHERE provider='youtube'
      ) WHERE retry_not_before>?
    ''',
                [_now],
              )
              .single['deadline']
          as int?;
  return deadline == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(deadline);
}

void _event(
  Database db,
  int batch,
  String event, {
  int? job,
  ExecutionIssue? issue,
}) {
  db.execute(
    '''
    INSERT INTO authorized_queue_events(batch_id,job_id,event,issue,recorded_at)
    VALUES (?,?,?,?,?)
  ''',
    [batch, job, event, issue?.name, _now],
  );
}

AuthorizedBatch _batch(Database db, Row row) {
  final id = row['id'] as int;
  return (
    id: id,
    pending: [
      for (final job in db.select(
        '''
        SELECT j.id FROM authorized_batch_jobs q JOIN jobs j ON j.id=q.job_id
        WHERE q.batch_id=? AND q.outcome IS NULL AND q.item_paused=0 AND j.status='queued'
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
