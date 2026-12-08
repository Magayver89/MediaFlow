import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/execution/execution.dart';
import '../../domain/persistence/job_repository.dart';
import '../../services/catalog/windows_planning_paths.dart';
import '../../domain/catalog/youtube_link.dart';
import 'media_database.dart';
import 'sqlite_job_repository.dart';

final class SqliteExecutionRepository implements ExecutionRepository {
  const SqliteExecutionRepository(this.path);
  final String path;

  Future<T> _use<T>(T Function(MediaDatabase) action) {
    final filename = path;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(filename));
      try {
        return action(db);
      } finally {
        db.close();
      }
    });
  }

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  @override
  Future<List<ExecutionTask>> tasks() => _use(
    (db) => [
      for (final row in db.connection.select('''
      $_select, CASE WHEN superseded.artifact_id IS NULL THEN a.path END AS published,
        superseded.artifact_id AS superseded, a.height, a.bitrate,
        r.stage, r.issue, r.detail, r.staging, r.warnings
      $_from
      LEFT JOIN artifacts a ON j.id=a.job_id
      LEFT JOIN artifact_supersessions superseded ON superseded.artifact_id=a.id
      LEFT JOIN execution_runs r ON r.attempt_id=(SELECT max(id) FROM job_attempts WHERE job_id=j.id)
      ORDER BY j.id
      '''))
        _task(row),
    ],
  );

  @override
  Future<({ExecutionPlan plan, int attempt})?> claim(int jobId) => _use((db) {
    final source = db.connection.select(
      '$_select $_from WHERE j.id=? AND j.status=?',
      [jobId, 'queued'],
    );
    if (source.isEmpty) return null;
    final plan = _plan(source.single);
    if (plan == null) return null;
    final int attempt;
    try {
      attempt = SqliteJobRepository(db).startAttempt(
        jobId,
        queuedOnly: true,
        afterStart: (attempt) {
          db.connection.execute(
            'INSERT INTO execution_runs(attempt_id,stage,updated_at) VALUES (?,?,?)',
            [attempt, ExecutionStage.querying.name, _now],
          );
        },
      );
    } on StateError {
      return null;
    }
    return (plan: plan, attempt: attempt);
  });

  @override
  Future<void> phase(
    int jobId,
    int attempt,
    ExecutionStage phase, {
    String? staging,
  }) => _use(
    (db) => db.transaction(() {
      _active(db.connection, jobId, attempt);
      final status = switch (phase) {
        ExecutionStage.querying => 'querying',
        ExecutionStage.downloading => 'downloading',
        ExecutionStage.merging => 'merging',
        ExecutionStage.converting => 'converting',
        _ => 'validating',
      };
      db.connection.execute(
        'UPDATE jobs SET status=?, updated_at=max(updated_at,?) WHERE id=?',
        [status, _now, jobId],
      );
      db.connection.execute(
        'UPDATE execution_runs SET stage=?, staging=coalesce(?,staging), updated_at=? WHERE attempt_id=?',
        [phase.name, staging, _now, attempt],
      );
    }),
  );

  @override
  Future<void> assertReservation(
    ExecutionPlan plan,
    int attempt,
    String? physicalKey,
  ) => _use(
    (db) => db.transaction(
      () => _reservation(db.connection, plan, attempt, physicalKey),
    ),
  );

  @override
  Future<void> prepare(
    ExecutionPlan plan,
    int attempt,
    PublicationIntent intent,
  ) => _use(
    (db) => db.transaction(() {
      _reservation(db.connection, plan, attempt, plan.replacement?.physicalKey);
      db.connection.execute(
        'UPDATE execution_runs SET stage=?,intent=?,updated_at=? WHERE attempt_id=?',
        [
          ExecutionStage.publishing.name,
          jsonEncode({
            'stagedFile': intent.staging.value,
            'target': intent.path.value,
            'backup': intent.backup,
            'staged': artifactStampJson(intent.observation),
            if (plan.replacement != null)
              'previous': artifactStampJson(plan.replacement!),
            'durationMs': intent.media.durationMs,
            'height': intent.media.height,
            'bitrateKbps': intent.media.bitrateKbps,
            'videoCodec': intent.media.videoCodec,
            'audioCodec': intent.media.audioCodec,
            'audio': intent.media.audio.name,
          }),
          _now,
          attempt,
        ],
      );
    }),
  );

  @override
  Future<void> complete(
    ExecutionPlan plan,
    int attempt,
    PublicationIntent intent,
    List<String> warnings,
  ) => _use((db) {
    final media = intent.media;
    SqliteJobRepository(db).recordSuccess(
      plan.id,
      attempt,
      (
        path: intent.path,
        bytes: intent.observation.bytes,
        height: media.height,
        bitrate: media.bitrateKbps,
      ),
      afterStore: (id) {
        final connection = db.connection;
        final receipt = connection.select(
          "SELECT 1 FROM execution_runs WHERE attempt_id=? AND stage='publishing' AND intent IS NOT NULL",
          [attempt],
        );
        if (receipt.isEmpty) {
          throw StateError('Intenção de publicação ausente.');
        }
        connection.execute(
          '''
            INSERT INTO artifact_attestations(artifact_id,physical_key,sha256,duration_ms,video_codec,audio_codec,audio_expected)
            VALUES (?,?,?,?,?,?,?)
            ''',
          [
            id,
            intent.observation.physicalKey,
            intent.observation.sha256,
            media.durationMs,
            media.videoCodec,
            media.audioCodec,
            media.audio == AudioExpectation.absent ? 0 : 1,
          ],
        );
        connection.execute(
          '''
            INSERT OR IGNORE INTO artifact_supersessions(artifact_id,replacement_id,replaced_at)
            SELECT a.id,?,? FROM artifacts a
            LEFT JOIN planned_jobs p ON p.job_id=a.job_id
            LEFT JOIN artifact_path_owners owner ON owner.artifact_id=a.id
            WHERE a.id<>? AND (a.path=? COLLATE NOCASE OR p.file_key=? OR owner.path_key=?)
            ''',
          [id, _now, id, intent.path.value, plan.fileKey, plan.fileKey],
        );
        connection.execute(
          '''
            INSERT INTO artifact_path_owners(path_key,artifact_id) VALUES (?,?)
            ON CONFLICT(path_key) DO UPDATE SET artifact_id=excluded.artifact_id
            ''',
          [plan.fileKey, id],
        );
        connection.execute(
          "UPDATE execution_runs SET stage='done',warnings=?,updated_at=? WHERE attempt_id=?",
          [jsonEncode(warnings), _now, attempt],
        );
      },
    );
  });

  @override
  Future<void> finish(
    int jobId,
    int attempt,
    ExecutionIssue issue, {
    bool uncertain = false,
    String? detail,
  }) => _use((db) {
    final connection = db.connection;
    if (uncertain) {
      db.transaction(() {
        _active(connection, jobId, attempt);
        connection.execute(
          "UPDATE jobs SET status='interrupted',updated_at=max(updated_at,?) WHERE id=?",
          [_now, jobId],
        );
        connection.execute(
          "UPDATE job_attempts SET status='interrupted',ended_at=max(started_at,?) WHERE id=?",
          [_now, attempt],
        );
        connection.execute(
          "UPDATE execution_runs SET stage='blocked',issue=?,detail=?,updated_at=? WHERE attempt_id=?",
          [issue.name, detail, _now, attempt],
        );
      });
      return;
    }
    final result = switch (issue) {
      ExecutionIssue.cancelled => AttemptFailure.cancelled,
      ExecutionIssue.unavailable => AttemptFailure.unavailable,
      _ => AttemptFailure.failed,
    };
    SqliteJobRepository(db).failAttempt(
      jobId,
      attempt,
      result,
      afterFinish: () {
        final stage = issue == ExecutionIssue.cancelled
            ? ExecutionStage.cancelled
            : issue.blocks
            ? ExecutionStage.blocked
            : ExecutionStage.failed;
        connection.execute(
          'UPDATE execution_runs SET stage=?,issue=?,detail=?,updated_at=? WHERE attempt_id=?',
          [stage.name, issue.name, detail, _now, attempt],
        );
      },
    );
  });

  static void _active(Database db, int job, int attempt) {
    if (db.select(
      'SELECT 1 FROM job_attempts WHERE id=? AND job_id=? AND ended_at IS NULL',
      [attempt, job],
    ).isEmpty) {
      throw const ExecutionFailure(ExecutionIssue.unavailableTask);
    }
  }

  static void _reservation(
    Database db,
    ExecutionPlan plan,
    int attempt,
    String? physicalKey,
  ) {
    _active(db, plan.id, attempt);
    final own = db.select('SELECT file_key FROM planned_jobs WHERE job_id=?', [
      plan.id,
    ]);
    if (own.isEmpty || own.single['file_key'] != plan.fileKey) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    if (db
        .select(
          '''
      SELECT 1 FROM planned_jobs p JOIN jobs j ON p.job_id=j.id
      WHERE p.job_id<>? AND (p.file_key=? OR p.physical_file_key=?)
        AND j.status IN ('queued','querying','downloading','merging','converting','validating','paused','interrupted')
      LIMIT 1
      ''',
          [plan.id, plan.fileKey, physicalKey],
        )
        .isNotEmpty) {
      throw const ExecutionFailure(ExecutionIssue.conflict);
    }
  }
}

const _select = '''
SELECT j.id,j.youtube_id,j.playlist_id,j.destination,j.destination_key,j.status,
 j.output_format,j.quality,j.output_profile,p.file_key,p.folder_key,p.options,p.conflict,
 p.reuse_path,coalesce(p.original_title,v.title) AS title
''';
const _from = '''
FROM jobs j JOIN videos v ON j.youtube_id=v.youtube_id
LEFT JOIN planned_jobs p ON p.job_id=j.id
''';

Map<String, dynamic>? _options(Row row) {
  try {
    final raw = row['options'];
    final result = raw is String ? jsonDecode(raw) : null;
    return result is Map<String, dynamic> ? result : null;
  } on FormatException {
    return null;
  }
}

ExecutionPlan? _plan(Row row) {
  try {
    final options = _options(row);
    final videoId = row['youtube_id'] as String;
    final title = row['title'] as String?;
    if (options == null ||
        title == null ||
        !YoutubeLink.validVideoId(videoId)) {
      return null;
    }
    final format = options['format'];
    if (format != row['output_format'] || !{'mp4', 'mp3'}.contains(format)) {
      return null;
    }
    final profile = format == 'mp4'
        ? OutputProfile.video(
            VideoQuality.values.byName(options['quality'] as String),
          )
        : OutputProfile.audio(options['bitrateKbps'] as int);
    if ((profile.quality?.name ?? profile.bitrate.toString()) !=
        row['quality']) {
      return null;
    }
    final directory = WindowsPath.parse(row['destination'] as String);
    final file = WindowsPath.parse(options['file'] as String);
    final basename = p.windows.basename(file.value);
    final ext = p.windows.extension(basename);
    final decision = row['conflict'];
    if (WindowsPath.parse(p.windows.dirname(file.value)).identity !=
            directory.identity ||
        ext != '.$format' ||
        safeWindowsName(
              p.windows.basenameWithoutExtension(basename),
              explicit: true,
            ) !=
            p.windows.basenameWithoutExtension(basename) ||
        (decision != 'rename' &&
            basename != '${safeWindowsName(title)}.$format')) {
      return null;
    }
    final directoryKey = row['destination_key'] as String;
    final fileKey = row['file_key'] as String;
    if (directoryKey != row['folder_key'] ||
        p.windows.join(directoryKey, basename).toLowerCase() != fileKey) {
      return null;
    }
    final previous = readArtifactStamp(options['replacementObservation']);
    final reuse = row['reuse_path'] as String?;
    final origin = readArtifactStamp(options['reuseObservation']);
    if ((decision == 'replace') != (previous != null) ||
        (reuse != null) != (origin != null)) {
      return null;
    }
    return ExecutionPlan(
      id: row['id'] as int,
      videoId: videoId,
      title: title,
      profile: profile,
      directory: directory,
      directoryKey: directoryKey,
      file: file,
      fileKey: fileKey,
      playlistId: row['playlist_id'] as String?,
      subtitlesPending: options['subtitles'] == true,
      replacement: previous,
      reuseSource: reuse == null ? null : WindowsPath.parse(reuse),
      reuseObservation: origin,
    );
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  } on TypeError {
    return null;
  }
}

ExecutionTask _task(Row row) {
  final options = _options(row);
  final runnable = row['status'] == 'queued' && _plan(row) != null;
  final saved = row['stage'] as String?;
  final stage = saved == null
      ? switch (row['status']) {
          'queued' when runnable => ExecutionStage.waiting,
          'succeeded' => ExecutionStage.done,
          'failed' => ExecutionStage.failed,
          'cancelled' => ExecutionStage.cancelled,
          _ => ExecutionStage.blocked,
        }
      : ExecutionStage.values.byName(saved);
  return (
    id: row['id'] as int,
    title: row['title'] as String? ?? 'Título desconhecido',
    profile:
        '${(row['output_format'] as String).toUpperCase()} · ${_qualityLabel(row['quality'] as String)}',
    plannedPath: options?['file'] is String ? options!['file'] as String : null,
    publishedPath: row['published'] as String?,
    stagingPath: row['staging'] as String?,
    height: row['height'] as int?,
    bitrate: row['bitrate'] as int?,
    stage: stage,
    issue: row['issue'] == null
        ? (saved == null && stage == ExecutionStage.blocked
              ? ExecutionIssue.unavailableTask
              : null)
        : ExecutionIssue.values.byName(row['issue'] as String),
    detail: row['detail'] as String?,
    warnings: [
      if (row['warnings'] case final String warnings)
        ...(jsonDecode(warnings) as List).cast<String>(),
      if (row['superseded'] != null)
        'O arquivo foi substituído por outra tarefa.',
    ],
    runnable: runnable,
    subtitlesPending: options?['subtitles'] == true,
  );
}

String _qualityLabel(String quality) => switch (quality) {
  'original' => 'Original',
  'high' => 'Até 1080p',
  'medium' => 'Até 720p',
  'low' => 'Até 480p',
  _ => '$quality kbps',
};
