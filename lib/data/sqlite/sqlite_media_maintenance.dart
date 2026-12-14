import 'dart:io';
import 'dart:isolate';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../domain/persistence/download_library.dart';
import '../../domain/execution/execution.dart';
import '../../services/execution/windows_publication.dart';
import 'media_database.dart';

typedef LibrarySyncResult = ({
  int verified,
  int available,
  int removed,
  bool busy,
});
typedef StagingCleanupResult = ({
  int removed,
  int preserved,
  int unverified,
  bool busy,
});

final class SqliteMediaMaintenance {
  const SqliteMediaMaintenance(this.path);
  final String path;

  Future<LibrarySyncResult> synchronize({Set<String>? videoIds}) {
    const empty = (verified: 0, available: 0, removed: 0, busy: false);
    if (!Platform.isWindows || videoIds?.isEmpty == true) {
      return Future.value(empty);
    }
    return _exclusive(path, (db) {
      final rows = db.connection.select(
        '''
        SELECT a.id,a.path,j.id AS job_id,j.youtube_id,o.path_key,t.physical_key
        FROM artifacts a JOIN jobs j ON j.id=a.job_id
        LEFT JOIN artifact_attestations t ON t.artifact_id=a.id
        LEFT JOIN artifact_path_owners o ON o.artifact_id=a.id
        WHERE j.status='succeeded'
        AND (? IS NULL OR j.youtube_id IN (SELECT value FROM json_each(?)))
        AND NOT EXISTS (SELECT 1 FROM inactive_artifacts i WHERE i.artifact_id=a.id)
        AND NOT EXISTS (SELECT 1 FROM artifact_supersessions s WHERE s.artifact_id=a.id)
      ''',
        [videoIds == null ? null : 1, jsonEncode(videoIds?.toList())],
      );
      var verified = 0, available = 0, removed = 0;
      for (final row in rows) {
        verified++;
        final file = row['path'] as String;
        final identity = row['physical_key'] as String?;
        final observation = inspectPublishedPresence(
          file,
          identity,
          (state) => state,
        );
        if (observation == LibraryFileState.available) available++;
        if (observation != LibraryFileState.missing ||
            row['path_key'] == null) {
          continue;
        }
        if (db.transaction(() => _invalidateMissing(db.connection, row))) {
          removed++;
        }
      }
      for (final row in db.connection.select(
        '''
        SELECT id,path,stamp FROM subtitle_artifacts
        WHERE mode='separate' AND missing_at IS NULL
        AND (? IS NULL OR youtube_id IN (SELECT value FROM json_each(?)))
      ''',
        [videoIds == null ? null : 1, jsonEncode(videoIds?.toList())],
      )) {
        final proof = readArtifactStamp(jsonDecode(row['stamp'] as String));
        if (proof == null) continue;
        db.transaction(
          () => inspectPublishedPresence(
            row['path'] as String,
            proof.physicalKey,
            (state) {
              if (state == LibraryFileState.missing) {
                db.connection.execute(
                  'UPDATE subtitle_artifacts SET missing_at=? WHERE id=? AND stamp=? AND missing_at IS NULL',
                  [
                    DateTime.now().millisecondsSinceEpoch,
                    row['id'],
                    row['stamp'],
                  ],
                );
              }
            },
          ),
        );
      }
      return (
        verified: verified,
        available: available,
        removed: removed,
        busy: false,
      );
    }, (verified: 0, available: 0, removed: 0, busy: true));
  }

  Future<StagingCleanupResult> cleanStaging() => _exclusive(path, (db) {
    var removed = 0, preserved = 0, unverified = 0;
    for (final row in db.connection.select('''
      SELECT r.attempt_id,r.staging,j.destination,k.physical_key
      FROM execution_runs r JOIN job_attempts a ON a.id=r.attempt_id
      JOIN jobs j ON j.id=a.job_id
      LEFT JOIN staging_identities k ON k.attempt_id=r.attempt_id
      WHERE r.stage='done' AND a.status='succeeded' AND r.staging IS NOT NULL
      AND k.removed_at IS NULL
      AND NOT EXISTS (
        SELECT 1 FROM job_attempts active WHERE active.job_id=j.id AND active.ended_at IS NULL
      )
      AND NOT EXISTS (
        SELECT 1 FROM execution_retries retry JOIN execution_runs run
        ON run.attempt_id=retry.attempt_id
        WHERE retry.source_attempt_id=r.attempt_id AND run.stage<>'done'
      )
      AND NOT EXISTS (
        SELECT 1 FROM subtitle_attempts s WHERE s.staging=r.staging COLLATE NOCASE
        AND s.state IN ('pending','publishing','interrupted')
      )
    ''')) {
      final key = row['physical_key'];
      if (key is! String) {
        unverified++;
        continue;
      }
      try {
        if (!removeRecordedEmptyStage(
          row['staging'] as String,
          row['destination'] as String,
          key,
        )) {
          preserved++;
          continue;
        }
        removed++;
        db.connection.execute(
          'UPDATE staging_identities SET removed_at=? WHERE attempt_id=?',
          [DateTime.now().millisecondsSinceEpoch, row['attempt_id']],
        );
      } catch (_) {
        unverified++;
      }
    }
    return (
      removed: removed,
      preserved: preserved,
      unverified: unverified,
      busy: false,
    );
  }, (removed: 0, preserved: 0, unverified: 0, busy: true));
}

Future<T> _exclusive<T>(
  String database,
  T Function(MediaDatabase) action,
  T busy,
) => Isolate.run(() {
  final db = MediaDatabase.open(File(database));
  RandomAccessFile? lock;
  try {
    try {
      lock = File(
        p.join(p.dirname(database), 'execution.lock'),
      ).openSync(mode: FileMode.append);
      lock.lockSync(FileLock.exclusive, 0, 1);
    } on FileSystemException {
      return busy;
    }
    return action(db);
  } finally {
    lock?.closeSync();
    db.close();
  }
});

bool _invalidateMissing(Database db, Row row) {
  final artifact = row['id'],
      job = row['job_id'],
      key = row['path_key'],
      identity = row['physical_key'];
  final owned = db
      .select(
        r'''
    SELECT a.path FROM artifact_path_owners o JOIN artifacts a ON a.id=o.artifact_id
    JOIN artifact_attestations proof ON proof.artifact_id=a.id
    JOIN jobs owner ON owner.id=a.job_id
    WHERE o.artifact_id=? AND o.path_key=? AND proof.physical_key=? AND owner.status='succeeded'
    AND NOT EXISTS (SELECT 1 FROM inactive_artifacts i WHERE i.artifact_id=a.id)
    AND NOT EXISTS (SELECT 1 FROM artifact_supersessions s WHERE s.artifact_id=a.id)
    AND NOT EXISTS (
      SELECT 1 FROM planned_jobs p JOIN jobs j ON j.id=p.job_id
      WHERE (p.file_key=o.path_key OR p.physical_file_key=proof.physical_key)
      AND j.status IN ('queued','querying','downloading','merging','converting','validating','paused','interrupted')
    )
    AND NOT EXISTS(
      SELECT 1 FROM job_attempts attempt JOIN execution_runs r ON r.attempt_id=attempt.id
      WHERE r.intent IS NOT NULL AND r.stage<>'done'
      AND (attempt.job_id=owner.id OR
        CASE WHEN json_valid(r.intent) THEN json_extract(r.intent,'$.target') END=a.path COLLATE NOCASE)
    )
    AND NOT EXISTS (
      SELECT 1 FROM subtitle_attempts s
      WHERE s.state IN ('pending','publishing','interrupted')
      AND (s.media_artifact_id=a.id OR s.path_key=o.path_key)
    )
  ''',
        [artifact, key, identity],
      )
      .singleOrNull;
  if (owned == null || owned['path'] != row['path']) return false;
  return inspectPublishedPresence(row['path'] as String, identity as String?, (
    state,
  ) {
    if (state != LibraryFileState.missing) return false;
    db.execute('INSERT INTO inactive_artifacts VALUES (?,?)', [
      artifact,
      DateTime.now().millisecondsSinceEpoch,
    ]);
    db.execute(
      'DELETE FROM artifact_path_owners WHERE path_key=? AND artifact_id=?',
      [key, artifact],
    );
    db.execute(
      'UPDATE workspace_rows SET job_id=NULL,selected=0,redownload=1 WHERE job_id=?',
      [job],
    );
    db.execute('INSERT OR IGNORE INTO workspace_hidden_jobs VALUES (?)', [job]);
    return true;
  });
}
