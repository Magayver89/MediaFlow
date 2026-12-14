import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/subtitle_repository.dart';
import '../../domain/catalog/subtitle_selection.dart';
import '../../domain/execution/execution.dart';
import '../../domain/persistence/download_library.dart';
import '../../services/execution/windows_publication.dart';
import 'media_database.dart';

final class SqliteSubtitleRepository
    implements
        SubtitleRepository,
        SubtitleRecoveryRepository,
        ExistingMediaSubtitles {
  const SqliteSubtitleRepository(this.database);
  final String database;

  Future<T> _use<T>(T Function(MediaDatabase) action) {
    final path = database;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(path));
      try {
        return action(db);
      } finally {
        db.close();
      }
    });
  }

  @override
  Future<int> reserve(SubtitleTarget target) => _use(
    (database) => database.transaction(() {
      final db = database.connection;
      final key = target.file.identity;
      final source = target.track.automatic ? 'automatic' : 'official';
      if (target.mode == SubtitleMode.separate) {
        for (final old in db.select(
          '''
          SELECT id,path,stamp FROM subtitle_artifacts
          WHERE mode='separate' AND missing_at IS NULL
          AND (path_key=? OR (youtube_id=? AND language=? COLLATE NOCASE
                AND source=? AND format=? AND destination_key=?))
        ''',
          [
            key,
            target.videoId,
            target.track.language,
            source,
            target.format.name,
            target.directoryKey,
          ],
        )) {
          final stamp = readArtifactStamp(jsonDecode(old['stamp'] as String));
          final missing = inspectPublishedPresence(
            old['path'] as String,
            stamp?.physicalKey,
            (state) {
              if (state != LibraryFileState.missing) return false;
              db.execute(
                'UPDATE subtitle_artifacts SET missing_at=? WHERE id=? AND missing_at IS NULL',
                [_now, old['id']],
              );
              return true;
            },
          );
          if (!missing) throw const ExecutionFailure(ExecutionIssue.conflict);
        }
      }
      if (target.mode == SubtitleMode.embedded &&
          target.artifactId != null &&
          db
              .select(
                '''
        SELECT 1 FROM subtitle_artifacts WHERE media_artifact_id=? AND mode='embedded'
        AND language=? COLLATE NOCASE AND missing_at IS NULL
      ''',
                [target.artifactId, target.track.language],
              )
              .isNotEmpty) {
        throw const ExecutionFailure(ExecutionIssue.conflict);
      }
      if (db
          .select(
            '''
        SELECT 1 FROM subtitle_attempts WHERE path_key=?
        AND state IN ('pending','publishing','interrupted')
      ''',
            [key],
          )
          .isNotEmpty) {
        throw const ExecutionFailure(ExecutionIssue.conflict);
      }
      db.execute(
        '''
        INSERT INTO subtitle_attempts(youtube_id,job_id,media_artifact_id,
          language,source,format,mode,destination,path,path_key,state,created_at,updated_at)
        VALUES (?,?,?,?,?,?,?,?,?,?,'pending',?,?)
      ''',
        [
          target.videoId,
          target.jobId,
          target.artifactId,
          target.track.language,
          source,
          target.format.name,
          target.mode.name,
          target.directory.value,
          target.file.value,
          key,
          _now,
          _now,
        ],
      );
      return db.lastInsertRowId;
    }),
  );

  @override
  Future<void> stage(int attempt, String directory, String identity) =>
      _use((database) {
        final db = database.connection;
        db.execute(
          '''
      UPDATE subtitle_attempts SET staging=?,staging_identity=?,updated_at=?
      WHERE id=? AND state='pending'
    ''',
          [directory, identity, _now, attempt],
        );
        _requireChanged(db);
      });

  @override
  Future<void> prepare(
    int attempt,
    PublicationIntent intent, {
    ArtifactStamp? previous,
  }) => _use((database) {
    final db = database.connection;
    db.execute(
      '''
      UPDATE subtitle_attempts SET state='publishing',intent=?,updated_at=?
      WHERE id=? AND state='pending' AND path=?
    ''',
      [
        jsonEncode({
          'staged': intent.staging.value,
          'stamp': artifactStampJson(intent.observation),
          'backup': intent.backup,
          if (previous != null) 'previous': artifactStampJson(previous),
        }),
        _now,
        attempt,
        intent.path.value,
      ],
    );
    _requireChanged(db);
  });

  @override
  Future<void> complete(
    int attempt,
    SubtitleTarget target,
    PublicationIntent intent,
  ) => _use(
    (database) => database.transaction(() {
      final db = database.connection;
      final receipt = db.select(
        '''
        SELECT 1 FROM subtitle_attempts WHERE id=? AND state IN ('publishing','interrupted')
          AND path=? AND intent IS NOT NULL
      ''',
        [attempt, target.file.value],
      );
      if (receipt.isEmpty) {
        throw const ExecutionFailure(ExecutionIssue.uncertain);
      }
      if (target.mode == SubtitleMode.embedded &&
          target.jobId != null &&
          db
              .select(
                '''
        SELECT 1 FROM artifacts a JOIN artifact_attestations t ON t.artifact_id=a.id
        WHERE a.job_id=? AND a.path=? AND t.sha256=? AND t.physical_key=?
      ''',
                [
                  target.jobId,
                  target.file.value,
                  intent.observation.sha256,
                  intent.observation.physicalKey,
                ],
              )
              .isEmpty) {
        throw const ExecutionFailure(ExecutionIssue.uncertain);
      }
      _commit(db, attempt, target, intent.observation);
    }),
  );

  @override
  Future<void> fail(int attempt, ExecutionIssue issue) => _use((database) {
    final db = database.connection;
    db.execute(
      '''
      UPDATE subtitle_attempts SET state=CASE WHEN intent IS NOT NULL THEN 'interrupted'
        ELSE ? END,issue=?,updated_at=? WHERE id=? AND state<>'succeeded'
    ''',
      [
        issue == ExecutionIssue.conflict ? 'blocked' : 'failed',
        issue.name,
        _now,
        attempt,
      ],
    );
  });

  @override
  Future<void> note({
    required String videoId,
    required int? jobId,
    required int? artifactId,
    required WindowsPath destination,
    required OutputOptions options,
    ExecutionIssue? issue,
  }) => _use((database) {
    database.connection.execute(
      '''
      INSERT INTO subtitle_attempts(youtube_id,job_id,media_artifact_id,
        language,format,mode,destination,state,issue,created_at,updated_at)
      VALUES (?,?,?,?,?,?,?,?,?,?,?)
    ''',
      [
        videoId,
        jobId,
        artifactId,
        options.language,
        options.subtitleFormat.name,
        options.subtitleMode == SubtitleMode.embedded ? 'embedded' : 'separate',
        destination.value,
        issue == null ? 'unavailable' : 'failed',
        issue?.name,
        _now,
        _now,
      ],
    );
  });

  @override
  Future<List<SubtitleEntry>> entries({int? artifactId}) => _use(
    (database) => [
      for (final row in database.connection.select(
        '''
      SELECT s.*,v.title,store.id AS published_id,store.missing_at,
      coalesce(s.media_artifact_id,store.media_artifact_id) AS linked_artifact
      FROM subtitle_attempts s JOIN videos v ON v.youtube_id=s.youtube_id
      LEFT JOIN subtitle_artifacts store ON store.attempt_id=s.id
      WHERE (? IS NULL OR s.media_artifact_id=? OR store.media_artifact_id=?
        OR s.job_id=(SELECT job_id FROM artifacts WHERE id=?))
      ORDER BY s.id DESC LIMIT 1000
    ''',
        [artifactId, artifactId, artifactId, artifactId],
      ))
        (
          id: row['id'] as int,
          videoId: row['youtube_id'] as String,
          title: row['title'] as String?,
          language: row['language'] as String?,
          source: row['source'] as String?,
          format: row['format'] as String,
          mode: row['mode'] as String,
          state: row['missing_at'] == null ? row['state'] as String : 'missing',
          path: row['path'] as String?,
          destination: row['destination'] as String,
          mediaArtifactId: row['linked_artifact'] as int?,
          updatedAt: row['updated_at'] as int,
        ),
    ],
  );

  @override
  Future<({WindowsPath file, ArtifactStamp stamp})?> verifiedFile(int id) =>
      _use((database) {
        final row = database.connection
            .select(
              '''
        SELECT path,stamp FROM subtitle_artifacts WHERE attempt_id=?
        AND mode='separate' AND missing_at IS NULL
      ''',
              [id],
            )
            .singleOrNull;
        if (row == null) return null;
        final proof = readArtifactStamp(jsonDecode(row['stamp'] as String));
        if (proof == null) return null;
        return (
          file: WindowsPath.parse(row['path'] as String, localOnly: true),
          stamp: proof,
        );
      });

  @override
  Future<void> assertReplacement(
    SubtitleTarget target,
    ArtifactStamp expected,
  ) => _use(
    (database) => _assertReplacement(database.connection, target, expected),
  );

  static void _assertReplacement(
    Database db,
    SubtitleTarget target,
    ArtifactStamp expected,
  ) {
    if (db
        .select(
          '''
      SELECT 1 FROM artifacts a JOIN jobs j ON j.id=a.job_id
      JOIN artifact_attestations t ON t.artifact_id=a.id
      JOIN artifact_path_owners o ON o.artifact_id=a.id
      WHERE a.id=? AND j.youtube_id=? AND j.output_format='mp4'
      AND a.path=? AND o.path_key=? AND a.bytes=? AND t.sha256=? AND t.physical_key=?
      AND NOT EXISTS (SELECT 1 FROM artifact_supersessions WHERE artifact_id=a.id)
      AND NOT EXISTS (SELECT 1 FROM inactive_artifacts WHERE artifact_id=a.id)
    ''',
          [
            target.artifactId,
            target.videoId,
            target.file.value,
            target.file.identity,
            expected.bytes,
            expected.sha256,
            expected.physicalKey,
          ],
        )
        .isEmpty) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
  }

  @override
  Future<void> completeReplacement(
    int attempt,
    SubtitleTarget target,
    PublicationIntent intent,
    ArtifactStamp previous,
  ) => _use(
    (database) => database.transaction(() {
      final db = database.connection;
      _assertReplacement(db, target, previous);
      final id = target.artifactId!;
      final backup = intent.backup;
      if (backup == null ||
          db
              .select(
                '''
      SELECT 1 FROM subtitle_attempts WHERE id=? AND media_artifact_id=?
      AND state IN ('publishing','interrupted') AND path=? AND intent IS NOT NULL
    ''',
                [attempt, id, target.file.value],
              )
              .isEmpty) {
        throw const ExecutionFailure(ExecutionIssue.uncertain);
      }
      db.execute(
        'INSERT INTO media_previous_versions(artifact_id,subtitle_attempt_id,backup_path,stamp,replaced_at) VALUES (?,?,?,?,?)',
        [id, attempt, backup, jsonEncode(artifactStampJson(previous)), _now],
      );
      final proof = intent.observation;
      db.execute('UPDATE artifacts SET bytes=? WHERE id=?', [proof.bytes, id]);
      db.execute(
        'UPDATE artifact_attestations SET physical_key=?,sha256=? WHERE artifact_id=?',
        [proof.physicalKey, proof.sha256, id],
      );
      db.execute(
        "UPDATE subtitle_artifacts SET stamp=?,bytes=? WHERE media_artifact_id=? AND mode='embedded' AND missing_at IS NULL",
        [jsonEncode(artifactStampJson(proof)), proof.bytes, id],
      );
      _commit(db, attempt, target, proof);
    }),
  );

  @override
  Future<void> markInterrupted() => _use((database) {
    database.connection.execute(
      '''
      UPDATE subtitle_attempts SET state=CASE WHEN intent IS NULL THEN 'failed' ELSE 'interrupted' END,
      issue='interrupted',updated_at=? WHERE state IN ('pending','publishing')
    ''',
      [_now],
    );
  });

  @override
  Future<List<SubtitleRecovery>> pendingPublications() => _use((database) {
    final entries = <SubtitleRecovery>[];
    for (final row in database.connection.select('''
      SELECT s.*,v.title FROM subtitle_attempts s JOIN videos v ON v.youtube_id=s.youtube_id
      WHERE s.state='interrupted' AND s.intent IS NOT NULL AND s.staging_identity IS NOT NULL
    ''')) {
      try {
        final data =
            jsonDecode(row['intent'] as String) as Map<String, dynamic>;
        final stamp = readArtifactStamp(data['stamp']);
        final language = row['language'] as String;
        if (stamp == null || !validSubtitleLanguage(language)) continue;
        final previous = readArtifactStamp(data['previous']);
        final folder = WindowsPath.parse(
          row['destination'] as String,
          localOnly: true,
        );
        final file = WindowsPath.parse(row['path'] as String, localOnly: true);
        final mode = SubtitleMode.values.byName(row['mode'] as String);
        final format = SubtitleFormat.values.byName(row['format'] as String);
        entries.add((
          id: row['id'] as int,
          staging: row['staging'] as String,
          stagingIdentity: row['staging_identity'] as String,
          previous: previous,
          target: (
            videoId: row['youtube_id'] as String,
            title: row['title'] as String? ?? '',
            directory: folder,
            directoryKey: folder.identity,
            file: file,
            track: (
              language: language,
              automatic: row['source'] == 'automatic',
            ),
            format: format,
            mode: mode,
            jobId: row['job_id'] as int?,
            artifactId: row['media_artifact_id'] as int?,
          ),
          intent: (
            staging: WindowsPath.parse(
              data['staged'] as String,
              localOnly: true,
            ),
            path: file,
            observation: stamp,
            backup: data['backup'] as String?,
            media: MediaExpectation(
              format: mode == SubtitleMode.separate ? format.name : 'mp4',
            ),
          ),
        ));
      } on TypeError {
        continue;
      } on FormatException {
        continue;
      } on ArgumentError {
        continue;
      }
    }
    return entries;
  });

  @override
  Future<void> discardIntent(int attempt) => _use((database) {
    database.connection.execute(
      '''
      UPDATE subtitle_attempts SET state='failed',intent=NULL,issue='interrupted',updated_at=?
      WHERE id=? AND state='interrupted'
    ''',
      [_now, attempt],
    );
  });

  static void _commit(
    Database db,
    int attempt,
    SubtitleTarget target,
    ArtifactStamp proof,
  ) {
    final key = target.file.identity;
    final source = target.track.automatic ? 'automatic' : 'official';
    final format = target.mode == SubtitleMode.separate
        ? target.format.name
        : 'mov_text';
    db.execute(
      '''
      INSERT INTO subtitle_artifacts(attempt_id,youtube_id,media_artifact_id,
        language,source,format,mode,destination_key,path,path_key,stamp,bytes,created_at)
      VALUES (?,?,coalesce(?,(SELECT id FROM artifacts WHERE job_id=?)),?,?,?,?,?,?,?,?,?,?)
    ''',
      [
        attempt,
        target.videoId,
        target.artifactId,
        target.jobId,
        target.track.language,
        source,
        format,
        target.mode.name,
        target.directoryKey,
        target.file.value,
        key,
        jsonEncode(artifactStampJson(proof)),
        proof.bytes,
        _now,
      ],
    );
    db.execute(
      "UPDATE subtitle_attempts SET state='succeeded',issue=NULL,updated_at=? WHERE id=?",
      [_now, attempt],
    );
  }

  static void _requireChanged(Database db) {
    if (db.updatedRows != 1) {
      throw const ExecutionFailure(ExecutionIssue.uncertain);
    }
  }
}

int get _now => DateTime.now().millisecondsSinceEpoch;
