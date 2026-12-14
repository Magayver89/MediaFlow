import 'package:sqlite3/sqlite3.dart';
import '../../core/windows_path.dart';
import '../../domain/persistence/job_repository.dart';
import 'media_database.dart';

final class SqliteJobRepository implements JobRepository {
  SqliteJobRepository(this._database, {DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final MediaDatabase _database;
  final DateTime Function() _now;
  Database get _db => _database.connection;
  int get _timestamp => _now().millisecondsSinceEpoch;

  @override
  int enqueue({
    required String videoId,
    required OutputProfile profile,
    required WindowsPath destination,
    String? playlistId,
    int? position,
  }) {
    final time = _timestamp;
    try {
      return _database.transaction(() {
        if (playlistId != null &&
            _db.select(
              'SELECT 1 FROM playlist_items WHERE playlist_id = ? AND position = ? AND youtube_id = ?',
              [playlistId, position, videoId],
            ).isEmpty) {
          throw StateError('O item informado não pertence à playlist.');
        }
        _db.execute(
          '''
          INSERT INTO jobs(youtube_id, playlist_id, position, output_profile,
            output_format, quality, destination, destination_key, status, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'queued', ?, ?)
        ''',
          [
            videoId,
            playlistId,
            position,
            profile.identity,
            profile.format,
            profile.quality?.name ?? profile.bitrate,
            destination.value,
            destination.identity,
            time,
            time,
          ],
        );
        return _db.lastInsertRowId;
      });
    } on SqliteException catch (error) {
      if (error.extendedResultCode == 2067) throw const DuplicateActiveJob();
      rethrow;
    }
  }

  @override
  DownloadJob? find(int jobId) {
    final rows = _db.select('SELECT * FROM jobs WHERE id = ?', [jobId]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      id: jobId,
      videoId: row['youtube_id'] as String,
      playlistId: row['playlist_id'] as String?,
      position: row['position'] as int?,
      profile: row['output_profile'] as String,
      destination: WindowsPath.parse(row['destination'] as String),
      status: JobStatus.values.byName(row['status'] as String),
    );
  }

  @override
  List<JobAttempt> attempts(int jobId) => [
    for (final row in _db.select(
      'SELECT * FROM job_attempts WHERE job_id = ? ORDER BY number',
      [jobId],
    ))
      (
        id: row['id'] as int,
        number: row['number'] as int,
        status: JobStatus.values.byName(row['status'] as String),
        startedAt: _date(row['started_at'] as int),
        endedAt: row['ended_at'] == null ? null : _date(row['ended_at'] as int),
      ),
  ];

  static DateTime _date(int time) =>
      DateTime.fromMillisecondsSinceEpoch(time, isUtc: true);

  @override
  int startAttempt(
    int jobId, {
    bool queuedOnly = false,
    bool queuedRetry = false,
    int? retryFrom,
    void Function(int)? afterStart,
  }) => _database.transaction(() {
    final time = _timestamp;
    _db.execute(
      '''
      UPDATE jobs SET status='downloading', updated_at=max(updated_at, ?)
      WHERE id=? AND (
        (? IS NULL AND (status='queued' OR (?=0 AND status='interrupted')))
        OR (
          (status IN ('failed','cancelled') OR (?=1 AND status='queued'))
          AND ?=(SELECT max(id) FROM job_attempts WHERE job_id=jobs.id)
        )
      )
    ''',
      [
        time,
        jobId,
        retryFrom,
        queuedOnly ? 1 : 0,
        queuedRetry ? 1 : 0,
        retryFrom,
      ],
    );
    if (_db.updatedRows != 1) {
      throw StateError('A tarefa não está disponível para execução.');
    }
    _db.execute(
      '''
      INSERT INTO job_attempts(job_id, number, status, started_at)
      SELECT ?, coalesce(max(number), 0) + 1, 'downloading', ?
      FROM job_attempts WHERE job_id = ?
    ''',
      [jobId, time, jobId],
    );
    final attempt = _db.lastInsertRowId;
    afterStart?.call(attempt);
    return attempt;
  });

  @override
  void failAttempt(
    int jobId,
    int attemptId,
    AttemptFailure failure, {
    void Function()? afterFinish,
  }) {
    _database.transaction(() {
      _finish(jobId, attemptId, failure.name, _timestamp);
      afterFinish?.call();
    });
  }

  @override
  void recordSuccess(
    int jobId,
    int attemptId,
    ArtifactRecord artifact, {
    List<SubtitleRecord> subtitles = const [],
    void Function(int artifactId)? afterStore,
    void Function()? beforeStore,
  }) {
    _database.transaction(() {
      final time = _timestamp;
      beforeStore?.call();
      _finish(jobId, attemptId, 'succeeded', time);
      _db.execute(
        '''
        INSERT INTO artifacts(job_id, path, bytes, height, bitrate, created_at)
        VALUES (?, ?, ?, ?, ?, ?)
      ''',
        [
          jobId,
          artifact.path.value,
          artifact.bytes,
          artifact.height,
          artifact.bitrate,
          time,
        ],
      );
      final artifactId = _db.lastInsertRowId;
      for (final subtitle in subtitles) {
        _db.execute(
          '''
          INSERT INTO subtitles(artifact_id, language, source, format, mode, path)
          VALUES (?, ?, ?, ?, ?, ?)
        ''',
          [
            artifactId,
            subtitle.language,
            subtitle.source,
            subtitle.format,
            subtitle.mode,
            subtitle.path.value,
          ],
        );
      }
      afterStore?.call(artifactId);
    });
  }

  void _finish(int jobId, int attemptId, String status, int time) {
    _db.execute(
      '''
      UPDATE job_attempts SET status=?, ended_at=max(started_at, ?)
      WHERE id=? AND job_id=? AND ended_at IS NULL
    ''',
      [status, time, attemptId, jobId],
    );
    if (_db.updatedRows != 1) {
      throw StateError('A tentativa já foi encerrada ou é inválida.');
    }
    _db.execute(
      'UPDATE jobs SET status=?, updated_at=max(updated_at, ?) WHERE id=?',
      [status, time, jobId],
    );
  }

  @override
  int recoverInterrupted() => _database.transaction(() {
    final time = _timestamp;
    _db.execute(
      '''
      UPDATE job_attempts SET status='interrupted', ended_at=max(started_at, ?)
      WHERE ended_at IS NULL
    ''',
      [time],
    );
    _db.execute(
      '''
      UPDATE jobs SET status='interrupted', updated_at=max(updated_at, ?)
      WHERE status IN ('querying', 'downloading', 'merging', 'converting', 'validating')
    ''',
      [time],
    );
    return _db.updatedRows;
  });

  @override
  ArtifactRecord? findArtifact(int jobId) {
    final rows = _db.select('SELECT * FROM artifacts WHERE job_id = ?', [
      jobId,
    ]);
    if (rows.isEmpty) return null;
    final row = rows.single;
    return (
      path: WindowsPath.parse(row['path'] as String),
      bytes: row['bytes'] as int,
      height: row['height'] as int?,
      bitrate: row['bitrate'] as int?,
    );
  }

  @override
  List<SubtitleRecord> listSubtitles(int jobId) => [
    for (final row in _db.select(
      '''
      SELECT s.* FROM subtitles s JOIN artifacts a ON a.id=s.artifact_id
      WHERE a.job_id=? ORDER BY s.id
    ''',
      [jobId],
    ))
      (
        language: row['language'] as String,
        source: row['source'] as String,
        format: row['format'] as String,
        mode: row['mode'] as String,
        path: WindowsPath.parse(row['path'] as String),
      ),
  ];
}
