import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/workspace.dart';
import 'media_database.dart';
import 'sqlite_catalog_repository.dart';

final class SqliteWorkspaceRepository implements WorkspaceRepository {
  const SqliteWorkspaceRepository(this.path);
  final String path;

  Future<T> _use<T>(T Function(MediaDatabase) operation) {
    final filename = path;
    return Isolate.run(() {
      final database = MediaDatabase.open(File(filename));
      try {
        return database.transaction(() => operation(database));
      } finally {
        database.close();
      }
    });
  }

  @override
  Future<WorkspaceSnapshot> load() => _use((database) {
    final db = database.connection;
    final settings = db.select('SELECT * FROM workspace_settings').single;
    final folders = db.select('SELECT * FROM workspace_folders');
    return WorkspaceSnapshot(
      (
        destination: settings['destination'] as String,
        output: _options(settings['output']) ?? OutputOptions(),
        keepOriginal: settings['keep_original'] == 1,
      ),
      [
        for (final row in db.select('SELECT * FROM workspace_rows ORDER BY id'))
          (
            id: row['id'] as int,
            position: row['original_position'] as int,
            video: decodeCatalogMetadata(
              row['youtube_id'] as String?,
              row['metadata'] as String,
            ),
            playlistId: row['playlist_id'] as String?,
            playlistTitle: row['playlist_title'] as String?,
            jobId: row['job_id'] as int?,
            selected: row['selected'] == 1 && row['job_id'] == null,
            output: _options(row['output']),
            destination: row['destination'] as String?,
            decision: row['decision'] == null
                ? null
                : (
                    choice: ConflictChoice.values.byName(
                      row['decision'] as String,
                    ),
                    name: row['alternative'] as String?,
                  ),
            reuse: row['reuse'] == 1,
          ),
      ],
      {
        for (final row in folders)
          row['playlist_id'] as String: (
            destination: row['destination'] as String?,
            name: row['folder_name'] as String?,
            decision: ConflictChoice.values.byName(row['decision'] as String),
          ),
      },
      {
        for (final row in db.select('SELECT job_id FROM workspace_hidden_jobs'))
          row['job_id'] as int,
      },
      playlistOutputs: {
        for (final row in folders)
          row['playlist_id'] as String: ?_options(row['output']),
      },
      redownload: {
        for (final row in db.select(
          'SELECT id FROM workspace_rows WHERE redownload=1',
        ))
          row['id'] as int,
      },
    );
  });

  @override
  Future<int> append(CatalogResult result) => _use((database) {
    final db = database.connection;
    var added = 0;
    for (final item in result.items) {
      final source = jsonEncode([
        result.playlistId,
        if (result.playlistId != null) item.position,
        item.video.id,
      ]);
      final restored = item.video.id == null
          ? null
          : db
                .select(
                  '''
        SELECT j.id FROM workspace_hidden_jobs h JOIN jobs j ON j.id=h.job_id
        JOIN planned_jobs plan ON plan.job_id=j.id
        WHERE j.youtube_id=? AND j.status='queued'
          AND j.playlist_id IS ? AND j.position IS ?
          AND NOT EXISTS (SELECT 1 FROM workspace_rows WHERE job_id=j.id)
        ORDER BY j.id LIMIT 1
      ''',
                  [
                    item.video.id,
                    result.playlistId,
                    result.playlistId == null ? null : item.position,
                  ],
                )
                .singleOrNull?['id'];
      db.execute(
        '''
        INSERT INTO workspace_rows(source_key,playlist_id,playlist_title,original_position,youtube_id,metadata,selected,job_id)
        VALUES (?,?,?,?,?,?,?,?) ON CONFLICT(source_key) DO NOTHING
      ''',
        [
          source,
          result.playlistId,
          result.title,
          item.position,
          item.video.id,
          encodeCatalogMetadata(item.video),
          restored == null && result.playlistId == null && selectable(item)
              ? 1
              : 0,
          restored,
        ],
      );
      added += db.updatedRows;
    }
    if (result.playlistId != null && result.title != null) {
      db.execute(
        'UPDATE workspace_rows SET playlist_title=? WHERE playlist_id=?',
        [result.title, result.playlistId],
      );
    }
    final revealed = <String>{};
    for (final item in result.items) {
      if (item.video.id == null) continue;
      if (revealed.add(item.video.id!)) {
        db.execute(
          '''
          DELETE FROM workspace_hidden_jobs WHERE job_id IN
            (SELECT id FROM jobs WHERE youtube_id=? AND status='queued')
        ''',
          [item.video.id],
        );
      }
      db.execute(
        'UPDATE workspace_rows SET metadata=?, selected=CASE WHEN ? THEN 0 ELSE selected END WHERE youtube_id=?',
        [
          encodeCatalogMetadata(item.video),
          item.video.availability == Availability.unavailable ? 1 : 0,
          item.video.id,
        ],
      );
    }
    return added;
  });

  @override
  Future<void> updateVideo(VideoMetadata video) => _use((database) {
    database.connection.execute(
      'UPDATE workspace_rows SET metadata=?,selected=CASE WHEN ? THEN 0 ELSE selected END WHERE youtube_id=?',
      [
        encodeCatalogMetadata(video),
        video.availability == Availability.unavailable ? 1 : 0,
        video.id,
      ],
    );
  });

  @override
  Future<void> saveSettings(WorkspaceSettings settings) => _use((database) {
    database.connection.execute(
      'UPDATE workspace_settings SET destination=?,output=?,keep_original=? WHERE id=1',
      [
        settings.destination,
        jsonEncode(settings.output.toJson()),
        settings.keepOriginal ? 1 : 0,
      ],
    );
  });

  @override
  Future<void> saveFolder(String playlistId, WorkspaceFolder folder) =>
      _use((database) {
        database.connection.execute(
          '''
      INSERT INTO workspace_folders(playlist_id,destination,folder_name,decision)
      VALUES (?,?,?,?)
      ON CONFLICT(playlist_id) DO UPDATE SET
      destination=excluded.destination,folder_name=excluded.folder_name,decision=excluded.decision
    ''',
          [playlistId, folder.destination, folder.name, folder.decision.name],
        );
      });

  @override
  Future<void> savePlaylistOutput(String playlistId, OutputOptions? output) =>
      _use((database) {
        database.connection.execute(
          '''
          INSERT INTO workspace_folders(playlist_id,decision,output) VALUES (?,'none',?)
          ON CONFLICT(playlist_id) DO UPDATE SET output=excluded.output
          ''',
          [playlistId, output == null ? null : jsonEncode(output.toJson())],
        );
      });

  @override
  Future<void> select(Set<int> selected) => _use((database) {
    final db = database.connection;
    db.execute(
      'UPDATE workspace_rows SET selected=0 WHERE selected=1 AND job_id IS NULL',
    );
    final update = db.prepare(r'''
      UPDATE workspace_rows SET selected=1 WHERE id=? AND job_id IS NULL
        AND youtube_id IS NOT NULL AND json_extract(metadata,'$.availability')<>'unavailable'
    ''');
    try {
      for (final id in selected) {
        update.execute([id]);
      }
    } finally {
      update.close();
    }
  });

  @override
  Future<void> edit(
    int id, {
    required OutputOptions? output,
    required String? destination,
    required PathDecision? decision,
    required bool reuse,
  }) => _use((database) {
    database.connection.execute(
      '''
      UPDATE workspace_rows SET output=?,destination=?,decision=?,alternative=?,reuse=?
      WHERE id=? AND job_id IS NULL
    ''',
      [
        output == null ? null : jsonEncode(output.toJson()),
        destination,
        decision?.choice.name,
        decision?.name,
        reuse ? 1 : 0,
        id,
      ],
    );
  });

  @override
  Future<void> duplicate(int id) => _use((database) {
    database.connection.execute(
      '''
      INSERT INTO workspace_rows(playlist_id,playlist_title,original_position,youtube_id,metadata,selected,output,destination)
      SELECT playlist_id,playlist_title,original_position,youtube_id,metadata,0,output,destination
      FROM workspace_rows WHERE id=? AND youtube_id IS NOT NULL
    ''',
      [id],
    );
  });

  @override
  Future<WorkspaceRemoval> remove({
    int? rowId,
    int? jobId,
    ({String? playlistId})? group,
    Set<int> authorized = const {},
  }) {
    final leasePath = p.join(p.dirname(path), 'execution.lock');
    return _use((database) {
      final db = database.connection;
      RandomAccessFile? lease;
      var externalBatch = false;
      if (authorized.isEmpty) {
        try {
          lease = File(leasePath).openSync(mode: FileMode.append);
          lease.lockSync(FileLock.exclusive, 0, 1);
        } on FileSystemException {
          // Sem os IDs de outra instância, conserva a visibilidade dos pendentes.
          externalBatch = true;
        }
      }
      try {
        final protected = {
          ...authorized,
          for (final row in db.select(
            '''
        SELECT j.id FROM jobs j WHERE j.status IN
          ('querying','downloading','merging','converting','validating')
        OR (?=1 AND j.status='queued')
        OR (j.status='queued' AND EXISTS
          (SELECT 1 FROM authorized_batch_jobs q WHERE q.job_id=j.id AND q.outcome IS NULL))
        OR EXISTS (SELECT 1 FROM job_attempts a WHERE a.job_id=j.id AND a.ended_at IS NULL)
        OR EXISTS (SELECT 1 FROM execution_runs r JOIN job_attempts a ON a.id=r.attempt_id
          WHERE a.job_id=j.id AND r.intent IS NOT NULL AND r.stage<>'done')
      ''',
            [externalBatch ? 1 : 0],
          ))
            row['id'] as int,
        };
        final rows = db.select(
          '''
      SELECT r.id AS row_id, r.job_id, h.job_id IS NOT NULL AS hidden
      FROM workspace_rows r LEFT JOIN workspace_hidden_jobs h ON h.job_id=r.job_id
      WHERE (? IS NULL OR r.id=?) AND (? IS NULL OR r.job_id=?)
        AND (?=0 OR r.playlist_id IS ?)
      UNION ALL
      SELECT NULL, j.id, h.job_id IS NOT NULL FROM jobs j
      LEFT JOIN workspace_hidden_jobs h ON h.job_id=j.id
      WHERE ? IS NULL AND (? IS NULL OR j.id=?)
        AND (?=0 OR j.playlist_id IS ?)
        AND NOT EXISTS (SELECT 1 FROM workspace_rows WHERE job_id=j.id)
    ''',
          [
            rowId,
            rowId,
            jobId,
            jobId,
            group == null ? 0 : 1,
            group?.playlistId,
            rowId,
            jobId,
            jobId,
            group == null ? 0 : 1,
            group?.playlistId,
          ],
        );
        var removed = 0;
        var kept = 0;
        final delete = db.prepare('DELETE FROM workspace_rows WHERE id=?');
        final hide = db.prepare(
          'INSERT OR IGNORE INTO workspace_hidden_jobs VALUES (?)',
        );
        try {
          for (final row in rows) {
            final id = row['job_id'];
            if (protected.contains(id)) {
              kept++;
            } else if (row['hidden'] == 0) {
              if (row['row_id'] != null) delete.execute([row['row_id']]);
              if (id != null) hide.execute([id]);
              removed++;
            }
          }
        } finally {
          delete.close();
          hide.close();
        }
        if (rowId == null && jobId == null) {
          db.execute(
            '''
            DELETE FROM workspace_folders WHERE (?=0 OR playlist_id IS ?)
            AND playlist_id NOT IN (SELECT playlist_id FROM workspace_rows WHERE playlist_id IS NOT NULL)
            ''',
            [group == null ? 0 : 1, group?.playlistId],
          );
        }
        return (removed: removed, protected: kept);
      } finally {
        lease?.closeSync();
      }
    });
  }
}

OutputOptions? _options(Object? value) => value is String
    ? OutputOptions.fromJson(jsonDecode(value) as Map<String, dynamic>)
    : null;
