import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../domain/persistence/download_library.dart';
import 'media_database.dart';

final class SqliteDownloadLibrary implements DownloadLibrary {
  const SqliteDownloadLibrary(this.path);
  final String path;

  Future<T> _read<T>(T Function(MediaDatabase) read) {
    final filename = path;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(filename));
      try {
        return read(db);
      } finally {
        db.close();
      }
    });
  }

  @override
  Future<List<LibraryEntry>> entries({bool inactive = false}) => _read(
    (db) => [
      for (final row in db.connection.select(
        r'''
      SELECT a.id,j.id AS job_id,j.youtube_id,coalesce(plan.original_title,v.title) AS title,
        v.channel,coalesce(p.title,j.playlist_id) AS playlist,j.quality,j.output_format,
        coalesce(t.duration_ms,v.duration_ms) AS duration_ms,a.height,a.bitrate,a.created_at,
        a.path,a.bytes,t.physical_key,t.sha256,t.video_codec,t.audio_codec,
        CASE WHEN json_valid(plan.options) THEN json_extract(plan.options,'$.native.streamCopy') END AS stream_copy,
        (SELECT e.encoder FROM execution_encoders e JOIN job_attempts attempt ON attempt.id=e.attempt_id
          WHERE attempt.job_id=j.id AND attempt.status='succeeded' AND e.outcome='encoded'
          ORDER BY attempt.number DESC,e.sequence DESC LIMIT 1) AS encoder,
        EXISTS(SELECT 1 FROM artifact_supersessions AS s WHERE s.artifact_id=a.id) AS superseded
      FROM artifacts a JOIN jobs j ON j.id=a.job_id JOIN videos v ON v.youtube_id=j.youtube_id
      LEFT JOIN planned_jobs plan ON j.id=plan.job_id
      LEFT JOIN playlists p ON p.playlist_id=j.playlist_id
      LEFT JOIN artifact_attestations t ON a.id=t.artifact_id
      LEFT JOIN inactive_artifacts m ON m.artifact_id=a.id
      WHERE (m.artifact_id IS NOT NULL)=?
      ORDER BY a.created_at DESC,a.id DESC
    ''',
        [inactive ? 1 : 0],
      ))
        (
          id: row['id'] as int,
          jobId: row['job_id'] as int,
          videoId: row['youtube_id'] as String,
          title: row['title'] as String? ?? 'Título desconhecido',
          channel: row['channel'] as String?,
          playlist: row['playlist'] as String?,
          requested: row['quality'] as String,
          mode: row['output_format'] as String,
          videoCodec: row['video_codec'] as String?,
          audioCodec: row['audio_codec'] as String?,
          encoder: row['encoder'] as String?,
          streamCopy: row['stream_copy'] == 1,
          durationMs: row['duration_ms'] as int?,
          height: row['height'] as int?,
          bitrate: row['bitrate'] as int?,
          createdAt: row['created_at'] as int,
          file: (
            path: row['path'] as String,
            format: row['output_format'] == 'original'
                ? p.windows
                      .extension(row['path'] as String)
                      .replaceFirst('.', '')
                      .toLowerCase()
                : row['output_format'] as String,
            bytes: row['bytes'] as int,
            physicalKey: row['physical_key'] as String?,
            sha256: row['sha256'] as String?,
            superseded: row['superseded'] == 1,
          ),
        ),
    ],
  );

  @override
  Future<List<LibraryAttempt>> attempts(int jobId) => _read(
    (db) => [
      for (final row in db.connection.select(
        '''
      SELECT a.number,a.status,a.started_at,
        (SELECT encoder FROM execution_encoders
          WHERE attempt_id=a.id AND outcome='encoded' ORDER BY sequence DESC LIMIT 1) AS encoder
      FROM job_attempts a WHERE a.job_id=? ORDER BY a.number DESC
    ''',
        [jobId],
      ))
        (
          number: row['number'] as int,
          status: row['status'] as String,
          startedAt: row['started_at'] as int,
          encoder: row['encoder'] as String?,
        ),
    ],
  );
}
