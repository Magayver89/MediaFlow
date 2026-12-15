import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_job_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_library_repository.dart';
import 'package:mediaflow/domain/catalog/catalog_repository.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/artifact_observation.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:path/path.dart' as p;

const _first = 'aBcDeFg1234';
const _second = 'aBcDeFg1235';
const _original = OutputProfile.video(VideoQuality.original);
const _high = OutputProfile.video(VideoQuality.high);

final class _Validator implements MediaValidation {
  final states = <String, ArtifactValidity>{};
  final records = <PlannedHistory>[];
  final measurements = <(int?, int?), ArtifactValidity>{};
  @override
  Future<ArtifactValidity> verify(PlannedHistory record) async {
    records.add(record);
    return measurements[(record.height, record.bitrate)] ??
        states[record.artifact?.identity] ??
        ArtifactValidity.unknown;
  }
}

CatalogItem _item(
  int position,
  String? id,
  String? title, {
  String? channel,
  bool available = true,
}) => (
  position: position,
  video: VideoMetadata(
    id: id,
    title: title,
    channel: channel,
    availability: available ? Availability.available : Availability.unavailable,
  ),
);

void main() {
  late Directory temp;
  late File db;
  late SqliteCatalogRepository repo;
  late DownloadPlanner planner;
  late _Validator validator;
  late WindowsPath destination;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mediaflow-planning-test-');
    addTearDown(() => temp.delete(recursive: true));
    db = File(p.join(temp.path, 'library.db'));
    repo = SqliteCatalogRepository(db.path);
    validator = _Validator();
    planner = DownloadPlanner(repo, const WindowsPlanningPaths(), validator);
    destination = WindowsPath.parse(temp.path);
  });

  PlanningRequest request(
    CatalogResult catalog, {
    OutputOptions? output,
    Set<int> selected = const {1},
    Map<int, OutputOptions> individual = const {},
    Map<int, PathDecision> decisions = const {},
    String? folder,
    ConflictChoice folderDecision = ConflictChoice.none,
    Set<int> reuse = const {},
  }) => PlanningRequest(
    catalog: catalog,
    destination: destination,
    global: output ?? OutputOptions(),
    selected: selected,
    individual: individual,
    decisions: decisions,
    folderName: folder,
    folderDecision: folderDecision,
    reuse: reuse,
  );

  test(
    'seleção global, inversão, pesquisa e estado indisponível',
    () async {
      final catalog = await repo.saveMetadata(
        CatalogResult(
          [
            _item(1, _first, 'Um vídeo', channel: 'Canal A'),
            _item(2, _second, 'Outro vídeo', channel: 'Canal B'),
            _item(3, null, '[Private video]', available: false),
          ],
          playlistId: 'PL-fixture',
          title: 'Playlist',
        ),
      );
      final selection = CatalogSelection()..all(catalog.items);
      expect(selection.positions, {1, 2});
      expect(
        selection.search(catalog.items, 'canal b').map((item) => item.position),
        [2],
      );
      expect(selection.positions, {1, 2});
      selection.none();
      expect(selection.positions, isEmpty);
      selection.positions.add(1);
      selection.invert(catalog.items);
      expect(selection.positions, {2});
      final plans = await planner.preview(
        request(catalog, selected: selection.positions),
        all: true,
      );
      selection.newOnly(plans);
      expect(selection.positions, {1, 2});
      expect(plans[2].state, PlanState.unavailable);
    },
    skip: !Platform.isWindows,
  );

  test(
    'migra v1 transacionalmente e preserva detalhes omitidos',
    () async {
      final old = MediaDatabase.open(db, migrations: initialMigrations);
      final library = SqliteLibraryRepository(old);
      library.saveVideo((
        id: _first,
        title: 'Título original',
        channel: 'Canal',
        durationMs: 12000,
      ));
      final previousJob = SqliteJobRepository(
        old,
      ).enqueue(videoId: _first, profile: _original, destination: destination);
      final priorLedger = old.connection
          .select('SELECT * FROM schema_migrations')
          .single;
      old.close();

      final merged = await repo.saveMetadata(
        CatalogResult([
          (
            position: 1,
            video: const VideoMetadata(
              id: _first,
              officialLanguages: ['pt-BR'],
              availability: Availability.available,
            ),
          ),
        ]),
      );
      expect(merged.items.single.video.title, 'Título original');
      final flat = await repo.saveMetadata(
        CatalogResult(
          [
            (position: 1, video: const VideoMetadata(id: _first)),
            _item(2, null, '[Deleted video]', available: false),
          ],
          playlistId: 'PL-fixture',
          title: 'Playlist',
        ),
      );
      expect(flat.items.first.video.channel, 'Canal');
      expect(flat.items.first.video.durationMs, 12000);
      expect(flat.items.first.video.officialLanguages, ['pt-BR']);
      expect(flat.items.first.video.availability, Availability.available);
      final migrated = MediaDatabase.open(db);
      addTearDown(migrated.close);
      expect(migrated.versions.schemaVersion, mediaMigrations.last.version);
      expect(
        migrated.connection
            .select('SELECT * FROM schema_migrations WHERE version=1')
            .single,
        priorLedger,
      );
      expect(
        SqliteJobRepository(migrated).find(previousJob)?.status,
        JobStatus.queued,
      );
      expect(
        migrated.connection
            .select(
              'SELECT youtube_id FROM catalog_playlist_slots ORDER BY position',
            )
            .map((row) => row['youtube_id']),
        [_first, null],
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'congela preferências individuais e ignora repetição ativa concorrente',
    () async {
      final catalog = await repo.saveMetadata(
        CatalogResult(
          [
            _item(1, _first, 'Raça Negra - Cheia de Manias'),
            _item(2, _second, 'Título II'),
            _item(3, null, null, available: false),
          ],
          playlistId: 'PL-fixture',
          title: 'Álbum',
        ),
      );
      final audio = OutputOptions(
        profile: OutputProfile.audio(224),
        subtitles: true,
        language: 'pt-BR',
        allowAutomatic: true,
        subtitleFormat: SubtitleFormat.vtt,
      );
      final global = OutputOptions(
        profile: _high,
        subtitles: true,
        subtitleMode: SubtitleMode.both,
      );
      final planned = request(
        catalog,
        output: global,
        selected: {1, 2, 3},
        individual: {2: audio},
      );
      final draft = await planner.preview(planned);
      expect(
        draft[0].file?.value,
        endsWith(r'Álbum\Raça Negra - Cheia de Manias.mp4'),
      );
      expect(draft[1].file?.value, endsWith(r'Álbum\Título II.mp3'));
      expect(draft[2].state, PlanState.unavailable);

      final counts = await Future.wait([
        repo.register(planned, draft),
        repo.register(planned, draft),
      ]);
      expect(counts.map((result) => result.added), unorderedEquals([2, 0]));
      expect(counts.map((result) => result.ignored), unorderedEquals([0, 2]));
      expect(counts.every((result) => result.blocked == 1), isTrue);
      expect(await Directory(p.join(temp.path, 'Álbum')).exists(), isFalse);
      expect((await repo.queued()).map((plan) => plan.title), [
        'Raça Negra - Cheia de Manias',
        'Título II',
      ]);

      final opened = MediaDatabase.open(db);
      addTearDown(opened.close);
      final rows = opened.connection.select(
        'SELECT j.position, p.options FROM jobs j JOIN planned_jobs p ON p.job_id=j.id ORDER BY j.position',
      );
      expect(rows.map((row) => row['position']), [1, 2]);
      final mp4 = jsonDecode(rows.first['options'] as String) as Map;
      final mp3 = jsonDecode(rows.last['options'] as String) as Map;
      expect(mp4, containsPair('subtitleMode', 'both'));
      expect(mp4, containsPair('quality', 'high'));
      expect(mp3, containsPair('subtitleMode', 'separate'));
      expect(mp3, containsPair('subtitleFormat', 'vtt'));
      expect(mp3, containsPair('bitrateKbps', 224));
      expect(mp3, containsPair('language', 'pt-BR'));
      expect(mp3, containsPair('allowAutomatic', true));
      expect(
        () => OutputOptions(
          profile: OutputProfile.audio(192),
          subtitleMode: SubtitleMode.embedded,
        ),
        throwsArgumentError,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'distingue IDs, qualidade e formato quando disputam um nome',
    () async {
      final catalog = await repo.saveMetadata(
        CatalogResult(
          [_item(1, _first, 'Mesmo Título'), _item(2, _second, 'MESMO TÍTULO')],
          playlistId: 'PL-A',
          title: 'Álbum',
        ),
      );
      final batch = request(catalog, selected: {1, 2});
      expect((await planner.preview(batch)).map((p) => p.state), [
        PlanState.conflict,
        PlanState.conflict,
      ]);
      final first = request(catalog);
      expect(
        (await planner.confirm(first, await planner.preview(first))).added,
        1,
      );
      expect((await planner.preview(first)).single.state, PlanState.queued);
      expect(
        (await planner.preview(
          request(catalog, output: OutputOptions(profile: _high)),
        )).single.state,
        PlanState.conflict,
      );
      expect(
        (await planner.preview(
          request(
            catalog,
            output: OutputOptions(profile: OutputProfile.audio(192)),
          ),
        )).single.state,
        PlanState.fresh,
      );

      final homonym = await repo.saveMetadata(
        CatalogResult(
          [_item(1, _second, 'Outro')],
          playlistId: 'PL-B',
          title: 'Álbum',
        ),
      );
      expect(
        (await planner.preview(request(homonym))).single.state,
        PlanState.conflict,
      );
      expect(
        (await planner.preview(
          request(homonym, folder: 'Outra pasta'),
        )).single.state,
        PlanState.fresh,
      );
      expect(
        (await planner.preview(
          request(homonym, folderDecision: ConflictChoice.ignore),
        )).single.state,
        PlanState.ignored,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'preserva o arquivo externo e exige decisão explícita',
    () async {
      final existing = File(p.join(temp.path, 'Título.mp4'))
        ..writeAsStringSync('conteúdo anterior');
      final catalog = await repo.saveMetadata(
        CatalogResult([_item(1, _first, 'Título')]),
      );
      expect(
        (await planner.preview(request(catalog))).single.state,
        PlanState.conflict,
      );
      final rename = request(
        catalog,
        decisions: {1: (choice: ConflictChoice.rename, name: 'Alternativo')},
      );
      expect(
        (await planner.preview(rename)).single.file?.value,
        endsWith('Alternativo.mp4'),
      );
      final replace = request(
        catalog,
        decisions: {1: (choice: ConflictChoice.replace, name: null)},
      );
      expect(
        (await planner.confirm(replace, await planner.preview(replace))).added,
        1,
      );
      expect(await existing.readAsString(), 'conteúdo anterior');
      expect(
        await File(p.join(temp.path, 'Alternativo.mp4')).exists(),
        isFalse,
      );
      final opened = MediaDatabase.open(db);
      addTearDown(opened.close);
      expect(
        opened.connection
            .select('SELECT conflict FROM planned_jobs')
            .single['conflict'],
        'replace',
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'revalida prévia se um arquivo aparece antes da confirmação',
    () async {
      final catalog = await repo.saveMetadata(
        CatalogResult([_item(1, _first, 'Título')]),
      );
      final plan = request(catalog);
      final draft = await planner.preview(plan);
      final later = File(p.join(temp.path, 'Título.mp4'))
        ..writeAsBytesSync([1]);
      expect((await planner.confirm(plan, draft)).blocked, 1);
      expect(await later.readAsBytes(), [1]);
    },
    skip: !Platform.isWindows,
  );

  test(
    'reconhece histórico por ID com título alterado e reaproveita só com autorização',
    () async {
      final media = File(p.join(temp.path, 'Nome anterior.mp4'))
        ..writeAsBytesSync([1, 2, 3]);
      final artifact = WindowsPath.parse(media.path);
      final catalog = await repo.saveMetadata(
        CatalogResult([_item(1, _first, 'Nome atual')]),
      );
      final opened = MediaDatabase.open(db);
      final jobs = SqliteJobRepository(opened);
      final job = jobs.enqueue(
        videoId: _first,
        profile: _original,
        destination: destination,
      );
      final attempt = jobs.startAttempt(job);
      jobs.recordSuccess(job, attempt, (
        path: artifact,
        bytes: 3,
        height: 720,
        bitrate: null,
      ));
      opened.close();

      final probe = request(catalog);
      for (final entry in {
        ArtifactValidity.valid: PlanState.valid,
        ArtifactValidity.missing: PlanState.missing,
        ArtifactValidity.invalid: PlanState.invalid,
        ArtifactValidity.unknown: PlanState.unknown,
      }.entries) {
        validator.states[artifact.identity] = entry.key;
        expect((await planner.preview(probe)).single.state, entry.value);
      }
      validator.states[artifact.identity] = ArtifactValidity.valid;
      final playlist = await repo.saveMetadata(
        CatalogResult(
          [_item(1, _first, 'Nome atual')],
          playlistId: 'PL-B',
          title: 'Outra playlist',
        ),
      );
      final offered = (await planner.preview(request(playlist))).single;
      expect(offered.state, PlanState.reusable);
      expect(offered.useReuse, isFalse);
      final authorized = request(playlist, reuse: {1});
      final rows = await planner.preview(authorized);
      expect(rows.single.useReuse, isTrue);
      final modificationTime = await media.lastModified();
      await media.writeAsBytes([3, 2, 1]);
      await media.setLastModified(modificationTime);
      expect((await planner.confirm(authorized, rows)).blocked, 1);
      await media.writeAsBytes([1, 2, 3]);
      final reviewedAgain = await planner.preview(authorized);
      expect((await planner.confirm(authorized, reviewedAgain)).added, 1);
      expect(
        await File(
          p.join(temp.path, 'Outra playlist', 'Nome atual.mp4'),
        ).exists(),
        isFalse,
      );
      expect(await media.readAsBytes(), [1, 2, 3]);
    },
    skip: !Platform.isWindows,
  );

  test(
    'não transfere validade entre medidas do mesmo caminho',
    () async {
      final mp4 = WindowsPath.parse(p.join(temp.path, 'antigo.mp4'));
      final mp3 = WindowsPath.parse(p.join(temp.path, 'antigo.mp3'));
      final elsewhere = WindowsPath.parse(p.join(temp.path, 'Outra pasta'));
      final catalog = await repo.saveMetadata(
        CatalogResult([_item(1, _first, 'Título novo')]),
      );
      final opened = MediaDatabase.open(db);
      const video = _original;
      final audio = OutputProfile.audio(192);
      try {
        final jobs = SqliteJobRepository(opened);
        for (final (profile, folder, artifact, height, rate) in [
          (video, destination, mp4, 720, null),
          (video, elsewhere, mp4, 480, null),
          (audio, destination, mp3, null, 192),
          (audio, elsewhere, mp3, null, 128),
        ]) {
          final id = jobs.enqueue(
            videoId: _first,
            profile: profile,
            destination: folder,
          );
          jobs.recordSuccess(id, jobs.startAttempt(id), (
            path: artifact,
            bytes: 3,
            height: height,
            bitrate: rate,
          ));
        }
      } finally {
        opened.close();
      }
      validator.measurements.addAll({
        (720, null): ArtifactValidity.valid,
        (480, null): ArtifactValidity.invalid,
        (null, 192): ArtifactValidity.valid,
        (null, 128): ArtifactValidity.invalid,
      });
      expect(
        (await planner.preview(request(catalog))).single.state,
        PlanState.valid,
      );
      expect(
        (await planner.preview(
          request(catalog, output: OutputOptions(profile: audio)),
        )).single.state,
        PlanState.valid,
      );
      expect(
        validator.records.map((record) => (record.height, record.bitrate)),
        containsAll([(720, null), (480, null), (null, 192), (null, 128)]),
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'associações conflitantes do mesmo caminho bloqueiam a deduplicação',
    () async {
      final file = File(p.join(temp.path, 'antigo.mp4'))
        ..writeAsStringSync('mídia de teste');
      final path = WindowsPath.parse(file.path);
      final stamp = (await observeArtifact(path))!;
      final first = await repo.saveMetadata(
        CatalogResult([_item(1, _first, 'Título novo')]),
      );
      await repo.saveMetadata(
        CatalogResult([_item(1, _second, 'Outro vídeo')]),
      );
      final opened = MediaDatabase.open(db);
      try {
        final jobs = SqliteJobRepository(opened);
        for (final videoId in [_first, _second]) {
          final id = jobs.enqueue(
            videoId: videoId,
            profile: _original,
            destination: destination,
          );
          jobs.recordSuccess(id, jobs.startAttempt(id), (
            path: path,
            bytes: stamp.bytes,
            height: 720,
            bitrate: null,
          ));
          opened.connection.execute(
            'INSERT INTO artifact_attestations(artifact_id,physical_key,sha256) '
            'SELECT id,?,? FROM artifacts WHERE job_id=?',
            [stamp.physicalKey, stamp.sha256, id],
          );
        }
      } finally {
        opened.close();
      }
      expect(
        (await repo.planningRecords({_first})).history.single.ambiguous,
        isTrue,
      );
      validator.states[path.identity] = ArtifactValidity.valid;
      expect(
        (await planner.preview(request(first))).single.state,
        PlanState.unknown,
      );
      expect(validator.records, isEmpty);
    },
    skip: !Platform.isWindows,
  );

  test(
    'confirmação bloqueia substituição quando bytes mudam sem alterar tamanho ou data',
    () async {
      final file = File(p.join(temp.path, 'Título.mp4'))
        ..writeAsStringSync('antes');
      final catalog = await repo.saveMetadata(
        CatalogResult([_item(1, _first, 'Título')]),
      );
      final plan = request(
        catalog,
        decisions: {1: (choice: ConflictChoice.replace, name: null)},
      );
      final reviewed = await planner.preview(plan);
      expect(reviewed.single.replacementStamp?.bytes, 5);
      final date = await file.lastModified();
      await file.writeAsString('outro');
      await file.setLastModified(date);
      expect((await planner.confirm(plan, reviewed)).blocked, 1);
      expect(await repo.queued(), isEmpty);
      expect(await file.readAsString(), 'outro');
    },
    skip: !Platform.isWindows,
  );

  test(
    'reservas concorrentes de hard links bloqueiam um dos planos',
    () async {
      final file = File(p.join(temp.path, 'Título A.mp4'))
        ..writeAsStringSync('fixture');
      final alias = p.join(temp.path, 'Título B.mp4');
      final shell = p.join(
        Platform.environment['SystemRoot']!,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      );
      final created = await Process.run(
        shell,
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'$ErrorActionPreference="Stop"; New-Item -ItemType HardLink -Path $env:MF_ALIAS -Target $env:MF_ORIG | Out-Null',
        ],
        environment: {'MF_ALIAS': alias, 'MF_ORIG': file.path},
      );
      expect(created.exitCode, 0, reason: created.stderr.toString());
      final first = await repo.saveMetadata(
        CatalogResult([_item(1, _first, 'Título A')]),
      );
      final second = await repo.saveMetadata(
        CatalogResult([_item(1, _second, 'Título B')]),
      );
      const replace = {1: (choice: ConflictChoice.replace, name: null)};
      final a = request(first, decisions: replace);
      final b = request(second, decisions: replace);
      final plans = await Future.wait([planner.preview(a), planner.preview(b)]);
      expect(plans[0].single.physicalFileKey, plans[1].single.physicalFileKey);
      expect(plans[0].single.fileKey, isNot(plans[1].single.fileKey));
      final results = await Future.wait([
        repo.register(a, plans.first),
        repo.register(b, plans.last),
      ]);
      expect(results.map((result) => result.added), unorderedEquals([0, 1]));
      expect(results.map((result) => result.blocked), unorderedEquals([0, 1]));
      expect(await File(alias).readAsString(), 'fixture');
      expect(await file.readAsString(), 'fixture');
    },
    skip: !Platform.isWindows,
  );

  test(
    'migração 3 conserva registros do catálogo da versão 2',
    () {
      final old = MediaDatabase.open(
        db,
        migrations: mediaMigrations.take(2).toList(),
      );
      old.connection.execute(
        "INSERT INTO videos(youtube_id,title) VALUES ('original','Vídeo original')",
      );
      old.connection.execute(
        "INSERT INTO catalog_details VALUES ('original','{}')",
      );
      final before = old.connection.select(
        'SELECT * FROM schema_migrations ORDER BY version',
      );
      old.close();
      final current = MediaDatabase.open(db);
      addTearDown(current.close);
      expect(current.versions.schemaVersion, mediaMigrations.last.version);
      expect(
        current.connection.select(
          'SELECT * FROM schema_migrations WHERE version<=2 ORDER BY version',
        ),
        before,
      );
      expect(
        current.connection
            .select('SELECT youtube_id FROM catalog_details')
            .single['youtube_id'],
        'original',
      );
    },
    skip: !Platform.isWindows,
  );

  test('valida contêiner e streams de FFprobe e mantém resolução desconhecida', () {
    const record = MediaExpectation(bytes: 3, height: 720, format: 'mp4');
    expect(
      validateProbe(
        '{"format":{"format_name":"mov,mp4","size":"3","duration":"2.0","tags":{"major_brand":"isom"}},'
        '"streams":[{"codec_type":"video","codec_name":"h264","width":1280,"height":720,'
        '"disposition":{"attached_pic":0}}]}',
        record,
      ),
      ArtifactValidity.valid,
    );
    expect(
      validateProbe(
        '{"format":{"format_name":"mp3"},"streams":[{"codec_type":"audio"}]}',
        record,
      ),
      ArtifactValidity.invalid,
    );
    expect(validateProbe('{}', record), ArtifactValidity.unknown);
    expect(
      OutputOptions(profile: _high).resolutionFor(const VideoMetadata()),
      isNull,
    );
    const video = VideoMetadata(
      formats: [
        (id: null, extension: 'mp4', height: 1440, audio: false, video: true),
        (id: null, extension: 'mp4', height: 720, audio: false, video: true),
      ],
    );
    expect(OutputOptions(profile: _high).resolutionFor(video), 720);
    expect(
      OutputOptions(
        profile: const OutputProfile.video(VideoQuality.low),
      ).resolutionFor(video),
      isNull,
    );
  });
}
