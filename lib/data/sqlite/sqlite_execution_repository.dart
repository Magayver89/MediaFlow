import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/native_output.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/execution/execution.dart';
import '../../domain/execution/partial_transfer.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/persistence/job_repository.dart';
import '../../services/catalog/windows_planning_paths.dart';
import '../../domain/catalog/youtube_link.dart';
import 'media_database.dart';
import 'sqlite_job_repository.dart';

final class SqliteExecutionRepository
    implements
        ExecutionRepository,
        ExecutionStagingLog,
        ExecutionRecoveryRepository,
        PartialTransferRepository {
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
  Future<void> recordStageIdentity(int attempt, String identity) => _use((db) {
    db.connection.execute(
      'INSERT INTO staging_identities(attempt_id,physical_key) VALUES (?,?)',
      [attempt, identity],
    );
  });

  @override
  Future<void> finishStaging(
    int attempt, {
    required bool removed,
    String? warning,
  }) => _use((db) {
    db.transaction(() {
      if (removed) {
        db.connection.execute(
          'UPDATE staging_identities SET removed_at=? WHERE attempt_id=?',
          [_now, attempt],
        );
      }
      if (warning != null) {
        db.connection.execute(
          "UPDATE execution_runs SET warnings=json_insert(warnings,'\$[#]',?) WHERE attempt_id=? AND stage='done'",
          [warning, attempt],
        );
      }
    });
  });

  @override
  Future<List<ExecutionTask>> tasks() => _use(
    (db) => [
      for (final row in db.connection.select('''
      $_select, CASE WHEN superseded.artifact_id IS NULL AND missing.artifact_id IS NULL THEN a.path END AS published,
        superseded.artifact_id AS superseded, a.height, a.bitrate,
        r.stage, r.issue, r.detail, r.staging, r.warnings,
        enc.encoder, enc.device,
        r.attempt_id AS latest_attempt, es.attempt_id AS source_attempt,
        j.status IN ('failed','cancelled') AND
          r.intent IS NULL AND es.attempt_id IS NOT NULL
          AND coalesce(r.issue,'') NOT IN ('preservedSource','changed','conflict','database','uncertain')
        AS retry_available
      $_from
      LEFT JOIN artifacts a ON j.id=a.job_id
      LEFT JOIN artifact_supersessions superseded ON superseded.artifact_id=a.id
      LEFT JOIN inactive_artifacts missing ON missing.artifact_id=a.id
      LEFT JOIN execution_runs r ON r.attempt_id=(SELECT max(id) FROM job_attempts WHERE job_id=j.id)
      LEFT JOIN execution_encoders enc ON enc.attempt_id=r.attempt_id AND
        enc.sequence=(SELECT max(sequence) FROM execution_encoders WHERE attempt_id=r.attempt_id AND outcome='encoded')
      LEFT JOIN execution_retries er ON er.attempt_id=r.attempt_id
      LEFT JOIN execution_sources es ON es.attempt_id=coalesce(er.source_attempt_id,r.attempt_id)
      ORDER BY j.id
      '''))
        _task(row),
    ],
  );

  @override
  Future<PartialProof?> partialFor(ExecutionPlan plan, String format) => _use((
    db,
  ) {
    final row = db.connection
        .select(
          '''
      SELECT part.* FROM partial_transfers part
      JOIN job_attempts attempt ON attempt.id=part.attempt_id
      JOIN execution_runs run ON run.attempt_id=part.attempt_id
      JOIN staging_identities staging ON staging.attempt_id=part.attempt_id
      WHERE attempt.job_id=? AND part.youtube_id=? AND part.output_identity=?
        AND part.destination_key=? AND part.format_id=? AND staging.removed_at IS NULL
        AND attempt.status IN ('cancelled','failed') AND run.intent IS NULL
        AND part.staging_identity=staging.physical_key
      ORDER BY part.attempt_id DESC LIMIT 1
    ''',
          [plan.id, plan.videoId, plan.profile.identity, plan.fileKey, format],
        )
        .singleOrNull;
    if (row == null) return null;
    final stamp = readArtifactStamp(jsonDecode(row['stamp'] as String));
    if (stamp == null) return null;
    return (
      attempt: row['attempt_id'] as int,
      format: row['format_id'] as String,
      fingerprint: row['representation'] as String,
      stamp: stamp,
      file: WindowsPath.parse(row['path'] as String, localOnly: true),
      directoryIdentity: row['staging_identity'] as String,
    );
  });

  @override
  Future<void> recordPartial(
    ExecutionPlan plan,
    int attempt,
    PartialProof proof,
  ) => _use(
    (db) => db.transaction(() {
      _active(db.connection, plan.id, attempt);
      db.connection.execute(
        '''
        INSERT INTO partial_transfers VALUES (?,?,?,?,?,?,?,?,?)
        ON CONFLICT(attempt_id,format_id) DO UPDATE SET stamp=excluded.stamp
      ''',
        [
          attempt,
          proof.format,
          plan.videoId,
          plan.profile.identity,
          plan.fileKey,
          proof.fingerprint,
          proof.file.value,
          proof.directoryIdentity,
          jsonEncode(artifactStampJson(proof.stamp)),
        ],
      );
    }),
  );

  @override
  Future<ExecutionClaim?> claim(
    int jobId, {
    int? retryAttempt,
    ConversionPreferences? batchConversion,
  }) => _use((db) {
    final source = db.connection.select('$_select $_from WHERE j.id=?', [
      jobId,
    ]);
    if (source.isEmpty) return null;
    final plan = _plan(source.single);
    if (plan == null ||
        source.single['needs_review'] == 1 ||
        (retryAttempt == null && source.single['status'] != 'queued')) {
      return null;
    }
    final proof = retryAttempt == null
        ? null
        : _retrySources(db.connection, plan, retryAttempt);
    if (retryAttempt != null && proof == null) return null;
    final int attempt;
    late ConversionPreferences conversion;
    try {
      attempt = SqliteJobRepository(db).startAttempt(
        jobId,
        queuedOnly: true,
        queuedRetry: proof != null,
        retryFrom: retryAttempt,
        afterStart: (attempt) {
          conversion = ConversionPreferences.decode(
            (retryAttempt == null || source.single['status'] == 'queued'
                    ? source.single['authorized_conversion']
                    : null) ??
                batchConversion?.encode() ??
                db.connection
                    .select(
                      'SELECT preferences FROM conversion_settings WHERE id=1',
                    )
                    .singleOrNull?['preferences'],
          );
          db.connection.execute(
            'INSERT INTO execution_runs(attempt_id,stage,updated_at,conversion_preferences) VALUES (?,?,?,?)',
            [attempt, ExecutionStage.querying.name, _now, conversion.encode()],
          );
          if (proof != null) {
            _reservation(
              db.connection,
              plan,
              attempt,
              plan.replacement?.physicalKey,
            );
            db.connection.execute(
              'INSERT INTO execution_retries VALUES (?,?,?)',
              [attempt, retryAttempt, proof.attempt],
            );
          }
        },
      );
    } on StateError {
      return null;
    } on SqliteException catch (error) {
      if (error.extendedResultCode == 2067) {
        throw const ExecutionFailure(ExecutionIssue.conflict);
      }
      rethrow;
    }
    return (
      plan: plan,
      attempt: attempt,
      sources: proof?.sources,
      conversion: conversion,
    );
  });

  @override
  Future<void> recordEncoder(
    int jobId,
    int attempt,
    String encoder,
    String? device,
    String outcome,
  ) => _use(
    (db) => db.transaction(() {
      _active(db.connection, jobId, attempt);
      db.connection.execute(
        '''
          INSERT INTO execution_encoders(attempt_id,sequence,encoder,device,outcome,recorded_at)
          SELECT ?,coalesce(max(sequence),0)+1,?,?,?,? FROM execution_encoders WHERE attempt_id=?
        ''',
        [attempt, encoder, device, outcome, _now, attempt],
      );
    }),
  );

  @override
  Future<void> recordSources(
    ExecutionPlan plan,
    int attempt,
    PreservedSources sources,
  ) => _use(
    (db) => db.transaction(() {
      final connection = db.connection;
      _active(connection, plan.id, attempt);
      final stage = connection.select(
        'SELECT staging FROM execution_runs WHERE attempt_id=? AND intent IS NULL',
        [attempt],
      );
      if (stage.singleOrNull?['staging'] != sources.staging.value) {
        throw const ExecutionFailure(ExecutionIssue.preservedSource);
      }
      connection.execute('INSERT INTO execution_sources VALUES (?,?,?,?,?)', [
        attempt,
        plan.videoId,
        plan.profile.identity,
        plan.fileKey,
        _encodeSources(sources),
      ]);
    }),
  );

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
        ExecutionStage.downloading ||
        ExecutionStage.downloadingVideo ||
        ExecutionStage.downloadingAudio => 'downloading',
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
  ) => _use((db) => _storePublication(db, plan, attempt, intent, warnings));

  void _storePublication(
    MediaDatabase db,
    ExecutionPlan plan,
    int attempt,
    PublicationIntent intent,
    List<String> warnings, {
    int? recoveryBatch,
  }) {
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
      beforeStore: recoveryBatch == null
          ? null
          : () {
              final connection = db.connection;
              connection.execute(
                '''
          UPDATE job_attempts SET status='downloading',ended_at=NULL
          WHERE id=? AND job_id=? AND status='interrupted'
          AND EXISTS (SELECT 1 FROM authorized_batch_jobs WHERE batch_id=? AND job_id=?)
        ''',
                [attempt, plan.id, recoveryBatch, plan.id],
              );
              if (connection.updatedRows != 1) {
                throw const ExecutionFailure(ExecutionIssue.uncertain);
              }
              _reservation(
                connection,
                plan,
                attempt,
                plan.replacement?.physicalKey,
              );
              connection.execute(
                "UPDATE execution_runs SET stage='publishing' WHERE attempt_id=? AND intent IS NOT NULL",
                [attempt],
              );
            },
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
        if (recoveryBatch != null) {
          connection.execute(
            "UPDATE authorized_batch_jobs SET outcome='done' WHERE batch_id=? AND job_id=?",
            [recoveryBatch, plan.id],
          );
          _recoveryEvent(
            connection,
            recoveryBatch,
            plan.id,
            'publicationConfirmed',
          );
        }
      },
    );
  }

  @override
  Future<List<PublicationRecovery>> pendingPublications() => _use((db) {
    final candidates = <PublicationRecovery>[];
    for (final candidate in db.connection.select('''
      SELECT q.batch_id,q.job_id,attempt.id,run.intent,run.staging,k.physical_key
      FROM authorized_batch_jobs q JOIN job_attempts attempt ON attempt.job_id=q.job_id
      JOIN execution_runs run ON run.attempt_id=attempt.id
      JOIN staging_identities k ON k.attempt_id=attempt.id AND k.removed_at IS NULL
      WHERE attempt.status='interrupted' AND run.intent IS NOT NULL AND run.stage<>'done'
    ''')) {
      final row = db.connection.select('$_select $_from WHERE j.id=?', [
        candidate['job_id'],
      ]).singleOrNull;
      if (row == null) continue;
      final plan = _plan(row);
      if (plan == null) continue;
      try {
        final data =
            jsonDecode(candidate['intent'] as String) as Map<String, dynamic>;
        final proof = readArtifactStamp(data['staged']);
        final previous = readArtifactStamp(data['previous']);
        if (proof == null ||
            data['target'] != plan.file.value ||
            previous != plan.replacement) {
          continue;
        }
        candidates.add((
          plan: plan,
          attempt: candidate['id'] as int,
          batch: candidate['batch_id'] as int,
          stagePath: candidate['staging'] as String,
          stageIdentity: candidate['physical_key'] as String,
          intent: (
            staging: WindowsPath.parse(
              data['stagedFile'] as String,
              localOnly: true,
            ),
            path: plan.file,
            observation: proof,
            backup: data['backup'] as String?,
            media: MediaExpectation(
              format: plan.native?.extension ?? plan.profile.format,
              durationMs: data['durationMs'] as int?,
              height: data['height'] as int?,
              bitrateKbps: data['bitrateKbps'] as int?,
              videoCodec: data['videoCodec'] as String?,
              audioCodec: data['audioCodec'] as String?,
              audio: AudioExpectation.values.byName(data['audio'] as String),
            ),
          ),
        ));
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      } on ArgumentError {
        continue;
      }
    }
    return candidates;
  });

  @override
  Future<void> confirmRecovered(PublicationRecovery candidate) => _use(
    (db) => _storePublication(
      db,
      candidate.plan,
      candidate.attempt,
      candidate.intent,
      const ['Publicação confirmada após a recuperação.'],
      recoveryBatch: candidate.batch,
    ),
  );

  @override
  Future<void> reopenRecovered(PublicationRecovery candidate) => _use(
    (db) => db.transaction(() {
      final c = db.connection;
      c.execute(
        '''
        UPDATE jobs SET status='queued',updated_at=max(updated_at,?) WHERE id=? AND status='interrupted'
        AND EXISTS (SELECT 1 FROM authorized_batch_jobs WHERE batch_id=? AND job_id=?)
      ''',
        [_now, candidate.plan.id, candidate.batch, candidate.plan.id],
      );
      if (c.updatedRows != 1) {
        throw const ExecutionFailure(ExecutionIssue.uncertain);
      }
      c.execute(
        "UPDATE job_attempts SET status='cancelled' WHERE id=? AND job_id=? AND status='interrupted'",
        [candidate.attempt, candidate.plan.id],
      );
      if (c.updatedRows != 1) {
        throw const ExecutionFailure(ExecutionIssue.uncertain);
      }
      c.execute(
        '''
        UPDATE execution_runs SET stage='interrupted',intent=NULL,issue='interrupted',
          updated_at=? WHERE attempt_id=? AND intent IS NOT NULL
      ''',
        [_now, candidate.attempt],
      );
      if (c.updatedRows != 1) {
        throw const ExecutionFailure(ExecutionIssue.uncertain);
      }
      c.execute(
        'UPDATE authorized_batch_jobs SET outcome=NULL WHERE batch_id=? AND job_id=?',
        [candidate.batch, candidate.plan.id],
      );
      _recoveryEvent(
        c,
        candidate.batch,
        candidate.plan.id,
        'publicationReopened',
      );
    }),
  );

  static void _recoveryEvent(Database db, int batch, int job, String name) {
    db.execute(
      '''
      INSERT INTO authorized_queue_events(batch_id,job_id,event,recorded_at)
      VALUES (?,?,?,?)
    ''',
      [batch, job, name, _now],
    );
  }

  @override
  Future<void> finish(
    int jobId,
    int attempt,
    ExecutionIssue issue, {
    bool uncertain = false,
    String? detail,
  }) => _use((db) {
    final connection = db.connection;
    final hasIntent =
        issue == ExecutionIssue.database &&
        connection.select(
          'SELECT 1 FROM execution_runs WHERE attempt_id=? AND intent IS NOT NULL',
          [attempt],
        ).isNotEmpty;
    if (uncertain || hasIntent) {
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
      SELECT 1 FROM subtitle_attempts WHERE path_key=? AND job_id IS NOT ?
      AND state IN ('pending','publishing','interrupted')
    ''',
          [plan.fileKey, plan.id],
        )
        .isNotEmpty) {
      throw const ExecutionFailure(ExecutionIssue.uncertain);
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
SELECT j.id,j.youtube_id,j.playlist_id,j.position,j.destination,j.destination_key,j.status,
 v.channel,v.duration_ms,pl.title AS playlist_title,
 j.output_format,j.quality,j.output_profile,p.file_key,p.folder_key,p.options,p.conflict,
 p.reuse_path,p.authorized_conversion,coalesce(p.original_title,v.title) AS title,
 EXISTS (SELECT 1 FROM job_attempts a JOIN execution_runs r ON r.attempt_id=a.id
   WHERE a.job_id=j.id AND r.intent IS NOT NULL AND r.stage<>'done') AS needs_review
''';
const _from = '''
FROM jobs j JOIN videos v ON j.youtube_id=v.youtube_id
LEFT JOIN playlists pl ON pl.playlist_id=j.playlist_id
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
    if (format != row['output_format'] ||
        !{'mp4', 'mp3', 'original'}.contains(format)) {
      return null;
    }
    final profile = switch (format) {
      'mp4' => OutputProfile.video(
        VideoQuality.values.byName(options['quality'] as String),
      ),
      'original' => OutputProfile.original(
        VideoQuality.values.byName(options['quality'] as String),
      ),
      _ => OutputProfile.audio(options['bitrateKbps'] as int),
    };
    final native = NativePlan.read(options['native']);
    if ((format == 'original') != (native != null)) return null;
    final extension = native?.extension ?? profile.format;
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
        ext != '.$extension' ||
        safeWindowsName(
              p.windows.basenameWithoutExtension(basename),
              explicit: true,
            ) !=
            p.windows.basenameWithoutExtension(basename) ||
        (decision != 'rename' &&
            basename != '${safeWindowsName(title)}.$extension')) {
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
      native: native,
      output: options.containsKey('subtitleFormat')
          ? OutputOptions.fromJson(options)
          : null,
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
  final runnable =
      row['status'] == 'queued' &&
      row['needs_review'] != 1 &&
      _plan(row) != null;
  final saved = row['stage'] as String?;
  final stage = row['status'] == 'paused'
      ? ExecutionStage.paused
      : row['status'] == 'cancelled'
      ? ExecutionStage.cancelled
      : row['status'] == 'queued' && runnable
      ? ExecutionStage.waiting
      : row['status'] == 'interrupted' && row['needs_review'] != 1
      ? ExecutionStage.interrupted
      : saved == null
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
    playlistId: row['playlist_id'] as String?,
    playlistTitle: row['playlist_title'] as String?,
    position: row['position'] as int?,
    channel: row['channel'] as String?,
    durationMs: row['duration_ms'] as int?,
    profile:
        '${row['output_format'] == 'original' ? "Original · ${NativePlan.read(options?['native'])?.extension.toUpperCase() ?? "Sem conversão"}" : (row['output_format'] as String).toUpperCase()} · ${_qualityLabel(row['quality'] as String)}',
    plannedPath: options?['file'] is String ? options!['file'] as String : null,
    publishedPath: row['published'] as String?,
    stagingPath: row['staging'] as String?,
    height: row['height'] as int?,
    bitrate: row['bitrate'] as int?,
    stage: stage,
    issue: stage == ExecutionStage.cancelled
        ? ExecutionIssue.cancelled
        : row['issue'] == null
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
      if (row['source_attempt'] == null &&
          row['staging'] != null &&
          {'conversion', 'validation', 'cancelled'}.contains(row['issue']))
        'As origens desta tentativa não têm comprovação suficiente. Revise o planejamento.',
    ],
    runnable: runnable,
    subtitlesPending: options?['subtitles'] == true,
    retryAttempt: row['retry_available'] == 1 && _plan(row) != null
        ? row['latest_attempt'] as int?
        : null,
    encoder: row['encoder'] as String?,
    device: row['device'] as String?,
    requiresReconciliation: row['needs_review'] == 1,
  );
}

String _encodeSources(PreservedSources sources) {
  Map<String, Object?> track(SourceTrack value) => {
    'format': value.formatId,
    'stamp': artifactStampJson(value.stamp),
    'duration': value.durationMs,
    'height': value.height,
    'video': value.videoCodec,
    'audio': value.audioCodec,
  };
  return jsonEncode({
    'primary': track(sources.primary),
    if (sources.companion case final companion?) 'companion': track(companion),
    'artist': sources.artist,
    'album': sources.album,
    'year': sources.year,
  });
}

({int attempt, PreservedSources sources})? _retrySources(
  Database db,
  ExecutionPlan plan,
  int attempt,
) {
  if (plan.reuseSource != null) return null;
  final row = db
      .select(
        '''
    SELECT es.attempt_id, es.tracks, original.staging
    FROM job_attempts previous
    JOIN execution_runs r ON r.attempt_id=previous.id
    LEFT JOIN execution_retries retry ON retry.attempt_id=previous.id
    JOIN execution_sources es ON es.attempt_id=coalesce(retry.source_attempt_id,previous.id)
    JOIN execution_runs original ON original.attempt_id=es.attempt_id
    JOIN job_attempts owner ON owner.id=es.attempt_id AND owner.job_id=previous.job_id
    WHERE previous.id=? AND previous.job_id=? AND previous.ended_at IS NOT NULL
      AND previous.status IN ('failed','cancelled') AND r.intent IS NULL
      AND coalesce(r.issue,'') NOT IN ('preservedSource','changed','conflict','database','uncertain')
      AND es.video_id=? AND es.output_profile=? AND es.target_key=?
  ''',
        [attempt, plan.id, plan.videoId, plan.profile.identity, plan.fileKey],
      )
      .singleOrNull;
  if (row == null) return null;
  try {
    final data = jsonDecode(row['tracks'] as String) as Map<String, dynamic>;
    SourceTrack parse(Object? raw) {
      final value = raw as Map<String, dynamic>;
      final format = value['format'] as String;
      final stamp = readArtifactStamp(value['stamp']);
      final duration = value['duration'] as int;
      if (stamp == null ||
          stamp.bytes <= 0 ||
          duration <= 0 ||
          !RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,47}$').hasMatch(format)) {
        throw const FormatException();
      }
      return (
        formatId: format,
        stamp: stamp,
        durationMs: duration,
        height: value['height'] as int?,
        videoCodec: value['video'] as String?,
        audioCodec: value['audio'] as String?,
      );
    }

    return (
      attempt: row['attempt_id'] as int,
      sources: (
        staging: WindowsPath.parse(row['staging'] as String, localOnly: true),
        primary: parse(data['primary']),
        companion: data['companion'] == null ? null : parse(data['companion']),
        artist: data['artist'] as String?,
        album: data['album'] as String?,
        year: data['year'] as String?,
      ),
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}

String _qualityLabel(String quality) => switch (quality) {
  'original' => 'Original',
  'high' => 'Até 1080p',
  'medium' => 'Até 720p',
  'low' => 'Até 480p',
  _ => '$quality kbps',
};
