import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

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
        for (final row in db.select('SELECT * FROM workspace_folders'))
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
      db.execute(
        '''
        INSERT INTO workspace_rows(source_key,playlist_id,playlist_title,original_position,youtube_id,metadata,selected)
        VALUES (?,?,?,?,?,?,?) ON CONFLICT(source_key) DO NOTHING
      ''',
        [
          source,
          result.playlistId,
          result.title,
          item.position,
          item.video.id,
          encodeCatalogMetadata(item.video),
          result.playlistId == null && selectable(item) ? 1 : 0,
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
    for (final item in result.items) {
      if (item.video.id == null) continue;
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
      INSERT INTO workspace_folders VALUES (?,?,?,?)
      ON CONFLICT(playlist_id) DO UPDATE SET
      destination=excluded.destination,folder_name=excluded.folder_name,decision=excluded.decision
    ''',
          [playlistId, folder.destination, folder.name, folder.decision.name],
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
  Future<void> remove({
    int? rowId,
    int? jobId,
    Set<int> authorized = const {},
  }) => _use((database) {
    final db = database.connection;
    // A autorização local protege também tarefas do lote ainda sem tentativa.
    final protected = {
      ...authorized,
      for (final row in db.select('''
        SELECT j.id FROM jobs j WHERE j.status IN
          ('queued','querying','downloading','merging','converting','validating','paused','interrupted')
        OR EXISTS (SELECT 1 FROM execution_runs r JOIN job_attempts a ON a.id=r.attempt_id
          WHERE a.job_id=j.id AND r.intent IS NOT NULL AND r.stage<>'done')
      '''))
        row['id'] as int,
    };
    if (jobId == null) {
      final rows = rowId == null
          ? db.select('SELECT id,job_id FROM workspace_rows')
          : db.select('SELECT id,job_id FROM workspace_rows WHERE id=?', [
              rowId,
            ]);
      final delete = db.prepare('DELETE FROM workspace_rows WHERE id=?');
      try {
        for (final row in rows) {
          if (!protected.contains(row['job_id'])) delete.execute([row['id']]);
        }
      } finally {
        delete.close();
      }
    }
    if (rowId == null) {
      final recent = jobId == null
          ? db.select('SELECT id FROM jobs')
          : db.select('SELECT id FROM jobs WHERE id=?', [jobId]);
      final hide = db.prepare(
        'INSERT OR IGNORE INTO workspace_hidden_jobs VALUES (?)',
      );
      try {
        for (final job in recent) {
          if (!protected.contains(job['id'])) hide.execute([job['id']]);
        }
      } finally {
        hide.close();
      }
      if (jobId == null) {
        db.execute(
          'DELETE FROM workspace_folders WHERE playlist_id NOT IN (SELECT playlist_id FROM workspace_rows WHERE playlist_id IS NOT NULL)',
        );
      }
    }
  });
}

OutputOptions? _options(Object? value) => value is String
    ? OutputOptions.fromJson(jsonDecode(value) as Map<String, dynamic>)
    : null;
