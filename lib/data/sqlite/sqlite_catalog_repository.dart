import 'dart:convert';
import 'dart:io';
import '../../domain/execution/execution.dart';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/catalog_repository.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/native_output.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/thumbnail_url.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/execution/queue_limits.dart';
import 'media_database.dart';
import 'sqlite_media_maintenance.dart';
import 'sqlite_authorized_queue.dart';
import 'sqlite_library_repository.dart';

final class SqliteCatalogRepository implements AuthorizedCatalogRepository {
  const SqliteCatalogRepository(this.path);
  final String path;

  Future<T> _read<T>(T Function(MediaDatabase) action) {
    final location = path;
    return Isolate.run(() {
      final database = MediaDatabase.open(File(location));
      try {
        return action(database);
      } finally {
        database.close();
      }
    });
  }

  @override
  Future<CatalogResult> saveMetadata(CatalogResult result) async {
    await SqliteMediaMaintenance(path).synchronize(
      videoIds: result.items.map((item) => item.video.id).nonNulls.toSet(),
    );
    return _read(
      (database) => database.transaction(() {
        final db = database.connection;
        final library = SqliteLibraryRepository(database);
        final merged = <CatalogItem>[];
        for (final item in result.items) {
          var current = item.video;
          final id = current.id;
          if (id != null) {
            final detail = db.select(
              'SELECT metadata FROM catalog_details WHERE youtube_id=?',
              [id],
            );
            final existing = library.findVideo(id);
            final previous = detail.isNotEmpty
                ? decodeCatalogMetadata(id, detail.single['metadata'] as String)
                : existing == null
                ? null
                : VideoMetadata(
                    id: id,
                    title: existing.title,
                    channel: existing.channel,
                    durationMs: existing.durationMs,
                  );
            current = current.withPrevious(previous);
            library.saveVideo((
              id: id,
              title: current.title,
              channel: current.channel,
              durationMs: current.durationMs,
            ));
            db.execute(
              '''
              INSERT INTO catalog_details(youtube_id, metadata) VALUES (?, ?)
              ON CONFLICT(youtube_id) DO UPDATE SET metadata=excluded.metadata
              ''',
              [id, encodeCatalogMetadata(current)],
            );
          }
          merged.add((position: item.position, video: current));
        }
        final playlist = result.playlistId;
        var title = result.title;
        if (playlist != null) {
          title ??= library.findPlaylist(playlist)?.title;
          db.execute(
            '''
            INSERT INTO playlists(playlist_id, title) VALUES (?, ?)
            ON CONFLICT(playlist_id) DO UPDATE SET title=excluded.title
            ''',
            [playlist, title],
          );
          db.execute('DELETE FROM playlist_items WHERE playlist_id=?', [
            playlist,
          ]);
          db.execute('DELETE FROM catalog_playlist_slots WHERE playlist_id=?', [
            playlist,
          ]);
          for (final item in merged) {
            final id = item.video.id;
            db.execute(
              '''
              INSERT INTO catalog_playlist_slots(playlist_id, position, youtube_id, metadata)
              VALUES (?, ?, ?, ?)
              ''',
              [playlist, item.position, id, encodeCatalogMetadata(item.video)],
            );
            if (id != null) {
              db.execute('INSERT INTO playlist_items VALUES (?, ?, ?)', [
                playlist,
                item.position,
                id,
              ]);
            }
          }
        }
        return CatalogResult(
          List.unmodifiable(merged),
          playlistId: playlist,
          title: title,
          knownCount: result.knownCount,
          omittedPositions: result.omittedPositions,
        );
      }),
    );
  }

  @override
  Future<PlanningRecords> planningRecords(Set<String> videoIds) async {
    await SqliteMediaMaintenance(path).synchronize(videoIds: videoIds);
    return _read((database) {
      final db = database.connection;
      final history = <PlannedHistory>[];
      final ids = videoIds.toList();
      for (var start = 0; start < ids.length; start += 400) {
        final group = ids.skip(start).take(400).toList();
        final placeholders = List.filled(group.length, '?').join(',');
        final rows = db.select('''
        SELECT j.youtube_id, j.output_profile, j.output_format, j.destination,
          j.destination_key, a.path, a.bytes, a.height, a.bitrate,
          t.physical_key, t.sha256, t.duration_ms, t.video_codec, t.audio_codec,
          t.audio_expected,
          EXISTS (
            SELECT 1 FROM artifacts other
            JOIN jobs owner ON owner.id=other.job_id
            LEFT JOIN artifact_attestations proof ON proof.artifact_id=other.id
            WHERE other.id<>a.id AND owner.status='succeeded'
              AND NOT EXISTS (SELECT 1 FROM artifact_supersessions r WHERE r.artifact_id=other.id)
              AND NOT EXISTS (SELECT 1 FROM inactive_artifacts i WHERE i.artifact_id=other.id)
              AND (owner.youtube_id<>j.youtube_id OR owner.output_profile<>j.output_profile
                OR owner.output_format<>j.output_format)
              AND (other.path=a.path COLLATE NOCASE OR proof.physical_key=t.physical_key)
              AND (proof.sha256 IS NULL OR proof.sha256=t.sha256)
          ) AS ambiguous
        FROM jobs j LEFT JOIN artifacts a ON j.id=a.job_id
        LEFT JOIN artifact_attestations t ON t.artifact_id=a.id
        WHERE j.status='succeeded' AND j.youtube_id IN ($placeholders)
          AND NOT EXISTS (SELECT 1 FROM artifact_supersessions r WHERE r.artifact_id=a.id)
          AND NOT EXISTS (SELECT 1 FROM inactive_artifacts i WHERE i.artifact_id=a.id)
        ORDER BY j.id DESC
        ''', group);
        history.addAll(
          rows.map(
            (row) => (
              videoId: row['youtube_id'] as String,
              outputIdentity: row['output_profile'] as String,
              format: _publishedFormat(
                row['output_format'] as String,
                row['path'] as String?,
              ),
              destination: WindowsPath.parse(row['destination'] as String),
              destinationKey: row['destination_key'] as String,
              artifact: row['path'] == null
                  ? null
                  : WindowsPath.parse(row['path'] as String),
              bytes: row['bytes'] as int?,
              height: row['height'] as int?,
              bitrate: row['bitrate'] as int?,
              physicalKey: row['physical_key'] as String?,
              sha256: row['sha256'] as String?,
              ambiguous: row['ambiguous'] == 1,
              expectation: MediaExpectation(
                format: _publishedFormat(
                  row['output_format'] as String,
                  row['path'] as String?,
                ),
                bytes: row['bytes'] as int?,
                height: row['height'] as int?,
                bitrateKbps: row['output_format'] == 'original'
                    ? null
                    : row['bitrate'] as int?,
                durationMs: row['duration_ms'] as int?,
                videoCodec: row['video_codec'] as String?,
                audioCodec: row['audio_codec'] as String?,
                audio: switch (row['audio_expected']) {
                  0 => AudioExpectation.absent,
                  1 => AudioExpectation.required,
                  _ => AudioExpectation.optional,
                },
              ),
            ),
          ),
        );
      }
      return (
        history: history,
        active: [
          for (final row in db.select('''
          SELECT j.youtube_id, j.output_profile, j.output_format, j.destination,
            j.destination_key, p.file_key, p.physical_file_key
          FROM jobs j LEFT JOIN planned_jobs p ON p.job_id=j.id
          WHERE j.status IN ($_active)
          '''))
            (
              videoId: row['youtube_id'] as String,
              outputIdentity: row['output_profile'] as String,
              format: row['output_format'] as String,
              destinationKey: row['destination_key'] as String,
              destination: WindowsPath.parse(row['destination'] as String),
              fileKey: row['file_key'] as String?,
              physicalFileKey: row['physical_file_key'] as String?,
            ),
        ],
        folders: [
          for (final row in db.select('''
          SELECT DISTINCT j.playlist_id, coalesce(p.folder_key, j.destination_key) AS folder_key
          FROM jobs j LEFT JOIN planned_jobs p ON p.job_id=j.id
          WHERE j.playlist_id IS NOT NULL AND ($_folderClaim)
          '''))
            (
              playlistId: row['playlist_id'] as String,
              folderKey: row['folder_key'] as String,
            ),
        ],
      );
    });
  }

  @override
  Future<QueueResult> register(
    PlanningRequest request,
    List<PlannedItem> plans,
  ) async => (await registerBatch([(request: request, plans: plans)])).summary;

  @override
  Future<BatchRegistration> registerBatch(List<ReviewedGroup> groups) async =>
      (await _register(groups)).registration;

  @override
  Future<AuthorizedRegistration> registerWithAuthorization(
    List<ReviewedGroup> groups, {
    required List<int> existing,
    required bool keepOriginal,
    int? accessRevision,
  }) => _register(
    groups,
    existing: existing,
    keepOriginal: keepOriginal,
    accessRevision: accessRevision,
  );

  Future<AuthorizedRegistration> _register(
    List<ReviewedGroup> groups, {
    List<int>? existing,
    bool keepOriginal = false,
    int? accessRevision,
  }) {
    return _read(
      (database) => database.transaction(() {
        final db = database.connection;
        if (accessRevision != null &&
            db
                    .select(
                      'SELECT revision FROM access_configuration WHERE id=1',
                    )
                    .single['revision'] !=
                accessRevision) {
          throw const ExecutionFailure(ExecutionIssue.accessSourceChanged);
        }
        final now = DateTime.now().millisecondsSinceEpoch;
        var added = 0;
        var ignored = 0;
        var blocked = 0;
        final jobs = <int, int>{};
        final conversion =
            db
                .select(
                  'SELECT preferences FROM conversion_settings WHERE id=1',
                )
                .singleOrNull?['preferences'] ??
            '{}';
        for (final (request: request, plans: plans) in groups) {
          final playlist = request.catalog.playlistId;
          final folderDecision = request.folderDecision;
          for (final plan in plans.where(
            (plan) => request.selected.contains(plan.item.position),
          )) {
            if ({
              PlanState.valid,
              PlanState.queued,
              PlanState.ignored,
            }.contains(plan.state)) {
              ignored++;
              continue;
            }
            if (!registrable(plan.state) ||
                !selectable(plan.item) ||
                plan.file == null) {
              blocked++;
              continue;
            }
            final id = plan.item.video.id!;
            final output = plan.options;
            final path = plan.destination!;
            final rowId = plan.item.position;
            final position = playlist == null
                ? null
                : request.originalPositions[rowId] ?? rowId;
            if (request.fromWorkspace) {
              final workspace = db.select(
                'SELECT playlist_id,original_position,youtube_id,job_id FROM workspace_rows WHERE id=?',
                [rowId],
              ).singleOrNull;
              if (workspace == null ||
                  workspace['job_id'] != null ||
                  workspace['youtube_id'] != id ||
                  workspace['playlist_id'] != playlist ||
                  (playlist != null &&
                      workspace['original_position'] != position)) {
                blocked++;
                continue;
              }
            }
            if (!request.fromWorkspace &&
                playlist != null &&
                db
                    .select(
                      '''
          SELECT 1 FROM playlist_items WHERE playlist_id=? AND position=? AND youtube_id=?
          ''',
                      [playlist, position, id],
                    )
                    .isEmpty) {
              blocked++;
              continue;
            }
            final identity = db.select(
              '''
          SELECT 1 FROM jobs WHERE youtube_id=? AND output_profile=?
            AND destination_key IN (?, ?) AND status IN ($_active)
          ''',
              [id, output.identity, plan.destinationKey, path.identity],
            );
            if (identity.isNotEmpty) {
              ignored++;
              continue;
            }
            final fileAlreadyReserved = db
                .select(
                  '''
          SELECT 1 FROM planned_jobs p JOIN jobs j ON p.job_id=j.id
          WHERE (p.file_key=? OR p.physical_file_key=?) AND j.status IN ($_active)
          ''',
                  [plan.fileKey, plan.physicalFileKey],
                )
                .isNotEmpty;
            final folderAlreadyReserved =
                playlist != null &&
                folderDecision != ConflictChoice.replace &&
                db
                    .select(
                      '''
          SELECT 1 FROM jobs j LEFT JOIN planned_jobs p ON j.id=p.job_id
          WHERE j.playlist_id<>? AND coalesce(p.folder_key,j.destination_key) IN (?,?)
            AND ($_folderClaim)
          ''',
                      [playlist, plan.folderKey, path.identity],
                    )
                    .isNotEmpty;
            if (fileAlreadyReserved ||
                folderAlreadyReserved ||
                (plan.replacementStamp != null &&
                    !File(plan.file!.value).existsSync()) ||
                (plan.useReuse &&
                    (plan.reusable == null ||
                        plan.reuseStamp == null ||
                        !File(plan.reusable!.value).existsSync()))) {
              blocked++;
              continue;
            }
            db.execute(
              '''
          INSERT INTO jobs(youtube_id, playlist_id, position, output_profile,
            output_format, quality, destination, destination_key, status, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'queued', ?, ?)
          ''',
              [
                id,
                playlist,
                position,
                output.identity,
                output.profile.format,
                output.profile.quality?.name ?? output.profile.bitrate,
                path.value,
                plan.destinationKey,
                now,
                now,
              ],
            );
            final jobId = db.lastInsertRowId;
            db.execute(
              '''
          INSERT INTO planned_jobs(job_id,file_key,physical_file_key,folder_key,options,conflict,reuse_path,original_title,authorized_conversion)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
          ''',
              [
                jobId,
                plan.fileKey,
                plan.physicalFileKey,
                plan.folderKey,
                jsonEncode({
                  ...output.toJson(),
                  if (output.profile.format == 'original')
                    'native': chooseNative(
                      output.profile.quality!,
                      plan.item.video.native,
                    )!.toJson(),
                  'file': plan.file!.value,
                  'playlistFolderDecision': folderDecision.name,
                  'knownResolution': output.resolutionFor(plan.item.video),
                  if (plan.replacementStamp case final stamp?)
                    'replacementObservation': artifactStampJson(stamp),
                  if (plan.useReuse && plan.reuseStamp != null)
                    'reuseObservation': artifactStampJson(plan.reuseStamp!),
                }),
                plan.decision.choice == ConflictChoice.replace &&
                        plan.replacementStamp == null
                    ? ConflictChoice.none.name
                    : plan.decision.choice.name,
                plan.useReuse ? plan.reusable?.value : null,
                plan.item.video.title ?? '',
                request.fromWorkspace ? conversion : null,
              ],
            );
            if (request.fromWorkspace) {
              db.execute(
                'UPDATE workspace_rows SET job_id=?,selected=0,redownload=0 WHERE id=?',
                [jobId, rowId],
              );
            }
            jobs[rowId] = jobId;
            added++;
          }
        }
        final registration = (
          summary: (added: added, ignored: ignored, blocked: blocked),
          jobs: jobs,
        );
        final members = existing == null
            ? <int>{}
            : {...existing, ...jobs.values};
        if (members.isEmpty) {
          return (registration: registration, authorized: null);
        }
        final order = db
            .select(
              '''
          SELECT id FROM jobs WHERE id IN (SELECT value FROM json_each(?))
          ORDER BY playlist_id,coalesce(position,id),id
        ''',
              [jsonEncode(members.toList())],
            )
            .map((row) => row['id'] as int)
            .toList();
        if (order.length != members.length) {
          throw StateError('A seleção foi alterada antes da autorização.');
        }
        final limits = db
            .select(
              'SELECT download_limit,processing_limit FROM queue_settings WHERE id=1',
            )
            .singleOrNull;
        final configured = QueueLimits.read(
          limits?['download_limit'],
          limits?['processing_limit'],
        );
        final preferences = ConversionPreferences.decode(conversion);
        final effective = configured.effective(
          cpuOnly: preferences.encoder == VideoEncoder.cpu,
          logicalProcessors: Platform.numberOfProcessors,
        );
        final authorization = SqliteAuthorizedQueue.authorizeInTransaction(
          db,
          order,
          keepOriginal,
          preferences,
          configured: configured,
          effective: effective,
        );
        return (registration: registration, authorized: authorization);
      }),
    );
  }

  @override
  Future<List<QueuedPlan>> queued() => _read(
    (database) => [
      for (final row in database.connection.select('''
      SELECT j.id, coalesce(p.original_title,v.title) AS title, p.options
      FROM jobs j JOIN videos v ON j.youtube_id=v.youtube_id
      LEFT JOIN planned_jobs p ON p.job_id=j.id WHERE j.status='queued' ORDER BY j.id
      '''))
        (
          id: row['id'] as int,
          title: row['title'] as String? ?? 'Título desconhecido',
          plannedFile: row['options'] == null
              ? null
              : WindowsPath.parse(
                  (jsonDecode(row['options'] as String) as Map)['file']
                      as String,
                ),
        ),
    ],
  );
}

const _active =
    "'queued','querying','downloading','merging','converting','validating','paused','interrupted'";

const _folderClaim = '''j.status IN ($_active) OR (
  j.status='succeeded' AND NOT EXISTS (
    SELECT 1 FROM artifacts old WHERE old.job_id=j.id AND (
      EXISTS (SELECT 1 FROM inactive_artifacts i WHERE i.artifact_id=old.id)
      OR EXISTS (SELECT 1 FROM artifact_supersessions s WHERE s.artifact_id=old.id)
    )
  )
)''';

String _publishedFormat(String mode, String? path) =>
    mode == 'original' && path != null
    ? p.windows.extension(path).replaceFirst('.', '').toLowerCase()
    : mode;

String encodeCatalogMetadata(VideoMetadata data) => jsonEncode({
  'title': data.title,
  'channel': data.channel,
  'durationMs': data.durationMs,
  'thumbnail': approvedThumbnailUrl(data.thumbnail)?.toString(),
  'availability': data.availability.name,
  'native': data.native?.toJson(),
  'artist': data.artist,
  'formats': data.formats
      ?.map(
        (f) => {
          'id': f.id,
          'extension': f.extension,
          'height': f.height,
          'audio': f.audio,
          'video': f.video,
        },
      )
      .toList(),
  'official': data.officialLanguages,
  'automatic': data.automaticLanguages,
});

VideoMetadata decodeCatalogMetadata(String? id, String text) {
  final json = jsonDecode(text) as Map<String, dynamic>;
  return VideoMetadata(
    id: id,
    title: json['title'] as String?,
    channel: json['channel'] as String?,
    durationMs: json['durationMs'] as int?,
    native: NativeCatalog.read(json['native']),
    artist: json['artist'] as String?,
    thumbnail: approvedThumbnailUrl(json['thumbnail']),
    availability: Availability.values.byName(json['availability'] as String),
    formats: (json['formats'] as List?)?.map((value) {
      final f = value as Map;
      return (
        id: f['id'] as String?,
        extension: f['extension'] as String?,
        height: f['height'] as int?,
        audio: f['audio'] as bool,
        video: f['video'] as bool,
      );
    }).toList(),
    officialLanguages: (json['official'] as List?)?.cast<String>(),
    automaticLanguages: (json['automatic'] as List?)?.cast<String>(),
  );
}
