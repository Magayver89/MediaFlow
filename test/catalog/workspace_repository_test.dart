import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_download_library.dart';
import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_workspace_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_media_maintenance.dart';
import 'package:mediaflow/domain/catalog/catalog_repository.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/domain/persistence/download_library.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/artifact_observation.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:path/path.dart' as p;

const standalone = CatalogResult([
  (
    position: 1,
    video: VideoMetadata(
      id: 'aBcDeFg1234',
      title: 'Vídeo individual',
      channel: 'Canal A',
    ),
  ),
]);

CatalogResult playlist(
  String id,
  String title, {
  String video = 'aBcDeFg1234',
  String name = 'Vídeo individual',
}) => CatalogResult(
  [(position: 1, video: VideoMetadata(id: video, title: name))],
  playlistId: id,
  title: title,
);

void main() {
  late Directory root;
  late File file;
  late SqliteCatalogRepository catalog;
  late SqliteWorkspaceRepository workspace;
  late DownloadPlanner planner;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mediaflow-workspace-');
    file = File(p.join(root.path, 'workspace.db'));
    catalog = SqliteCatalogRepository(file.path);
    workspace = SqliteWorkspaceRepository(file.path);
    planner = DownloadPlanner(catalog, const _Paths(), const _Validator());
  });
  tearDown(() async => root.delete(recursive: true));

  Future<int> append(CatalogResult result) async =>
      workspace.append(await catalog.saveMetadata(result));

  test(
    'migração 9 preserva banco v8 e reverte integralmente o SQL em falha',
    () async {
      final legacy = MediaDatabase.open(
        file,
        migrations: mediaMigrations.take(8).toList(),
      );
      legacy.connection.execute(
        "INSERT INTO videos VALUES ('aBcDeFg1234','Mídia existente',NULL,NULL)",
      );
      legacy.connection.execute(
        '''
        INSERT INTO jobs VALUES (31,'aBcDeFg1234',NULL,NULL,
          'mp4-test','mp4','original',?,?,'succeeded',1,2)
        ''',
        [root.path, WindowsPath.parse(root.path).identity],
      );
      legacy.connection.execute(
        "INSERT INTO job_attempts VALUES (31,31,1,'succeeded',1,2)",
      );
      legacy.connection.execute(
        "INSERT INTO execution_runs(attempt_id,stage,updated_at) VALUES (31,'done',2)",
      );
      legacy.connection.execute(
        'INSERT INTO artifacts VALUES (31,31,?,8,480,NULL,2)',
        [p.join(root.path, 'Anterior.mp4')],
      );
      legacy.connection.execute(
        "INSERT INTO artifact_path_owners VALUES ('reserva-teste',31)",
      );
      legacy.close();
      expect(
        () => MediaDatabase.open(
          file,
          migrations: [
            ...mediaMigrations.take(8),
            const Migration(
              9,
              'invalid_test',
              'CREATE TABLE partial_migration(id INTEGER); SELECT * FROM unknown_test;',
            ),
          ],
        ),
        throwsA(isA<DatabaseFailure>()),
      );
      final rolledBack = MediaDatabase.open(
        file,
        migrations: mediaMigrations.take(8).toList(),
      );
      expect(rolledBack.versions.schemaVersion, 8);
      expect(
        rolledBack.connection.select(
          "SELECT name FROM sqlite_schema WHERE name='partial_migration'",
        ),
        isEmpty,
      );
      rolledBack.close();
      final current = MediaDatabase.open(file);
      expect(current.versions.schemaVersion, mediaMigrations.last.version);
      expect(
        current.connection.select('SELECT id FROM job_attempts').single['id'],
        31,
      );
      expect(
        current.connection
            .select('SELECT artifact_id FROM artifact_path_owners')
            .single['artifact_id'],
        31,
      );
      expect(
        current.connection.select('SELECT title FROM videos').single['title'],
        'Mídia existente',
      );
      expect(
        current.connection
            .select('PRAGMA integrity_check')
            .single
            .values
            .single,
        'ok',
      );
      expect(current.connection.select('PRAGMA foreign_key_check'), isEmpty);
      current.close();
    },
  );

  test(
    'acumula vídeo e duas playlists com posição 1 e restaura escolhas independentes',
    () async {
      expect(await append(standalone), 1);
      expect(await append(playlist('PL-one', 'Pasta A')), 1);
      var snapshot = await workspace.load();
      final first = snapshot.rows[0];
      final second = snapshot.rows[1];
      final audio = OutputOptions(
        profile: OutputProfile.audio(192),
        subtitles: true,
        language: 'pt-BR',
      );
      await workspace.saveSettings((
        destination: r'C:\Global',
        output: OutputOptions(
          profile: const OutputProfile.video(VideoQuality.medium),
        ),
        keepOriginal: true,
      ));
      await workspace.edit(
        first.id,
        output: audio,
        destination: r'C:\Individual',
        decision: (choice: ConflictChoice.rename, name: 'Edição autorizada'),
        reuse: true,
      );
      await workspace.saveFolder('PL-one', (
        destination: r'D:\Raiz A',
        name: 'Nome A',
        decision: ConflictChoice.replace,
      ));
      await workspace.select({first.id, second.id});

      expect(await append(playlist('PL-two', 'Pasta B')), 1);
      expect(await append(playlist('PL-one', 'Pasta A')), 0);
      expect(await append(standalone), 0);
      snapshot = await SqliteWorkspaceRepository(file.path).load();
      expect(snapshot.rows.map((row) => row.position), [1, 1, 1]);
      expect(snapshot.rows.map((row) => row.id).toSet(), hasLength(3));
      expect(snapshot.rows.where((row) => row.selected).map((row) => row.id), [
        first.id,
        second.id,
      ]);
      expect(snapshot.rows.first.output!.toJson(), audio.toJson());
      expect(snapshot.rows.first.decision?.name, 'Edição autorizada');
      expect(snapshot.rows.first.reuse, isTrue);
      expect(snapshot.settings.output.profile.quality, VideoQuality.medium);
      expect(snapshot.settings.keepOriginal, isTrue);

      final requests = snapshot.requests(defaultDestination: '', all: true);
      expect(requests.map((request) => request.destination.value), [
        r'C:\Individual',
        r'D:\Raiz A',
        r'C:\Global',
      ]);
      expect(requests.map((request) => request.folderName), [
        null,
        'Nome A',
        null,
      ]);
      expect(requests.map((request) => request.catalog.title), [
        null,
        'Pasta A',
        'Pasta B',
      ]);
      expect(await catalog.queued(), isEmpty);
      await workspace.duplicate(first.id);
      expect((await workspace.load()).rows, hasLength(4));
      expect(await append(standalone), 0);
      expect((await workspace.load()).rows.last.selected, isFalse);
    },
  );

  test(
    'confere colisões globais e só retorna os IDs revisados e autorizados',
    () async {
      await append(playlist('PL-one', 'Pasta A', name: 'Título compartilhado'));
      await append(
        playlist(
          'PL-two',
          'Pasta B',
          video: 'aBcDeFg1235',
          name: 'Título compartilhado',
        ),
      );
      final rows = (await workspace.load()).rows;
      await workspace.select(rows.map((row) => row.id).toSet());
      await workspace.saveFolder('PL-one', (
        destination: null,
        name: 'Mesmo nome',
        decision: ConflictChoice.none,
      ));
      await workspace.saveFolder('PL-two', (
        destination: null,
        name: 'Mesmo nome',
        decision: ConflictChoice.none,
      ));
      Future<List<ReviewedGroup>> preview() async => planner.previewBatch(
        (await workspace.load()).requests(defaultDestination: r'C:\Raiz'),
      );

      var previewed = await preview();
      expect(
        previewed.expand((group) => group.plans).map((plan) => plan.state),
        [PlanState.conflict, PlanState.conflict],
      );
      expect((await planner.confirmBatch(previewed)).jobs, isEmpty);
      expect(await catalog.queued(), isEmpty);

      await workspace.edit(
        rows[1].id,
        output: null,
        destination: r'C:\Novo',
        decision: null,
        reuse: false,
      );
      previewed = await preview();
      expect(
        previewed.expand((group) => group.plans).map((plan) => plan.state),
        [PlanState.fresh, PlanState.fresh],
      );
      final first = await planner.confirmBatch([previewed.first]);
      expect(first.jobs.keys.single, rows.first.id);
      expect(first.summary.added, 1);
      expect((await catalog.queued()).map((job) => job.id), first.jobs.values);
      final remaining = await workspace.load();
      expect(remaining.rows.first.jobId, first.jobs.values.single);
      expect(remaining.rows.first.selected, isFalse);
      expect(remaining.rows.last.jobId, isNull);
      expect(remaining.rows.last.selected, isTrue);
      expect((await planner.confirmBatch([previewed.first])).jobs, isEmpty);
    },
  );

  test(
    'detecta pasta compartilhada entre playlists mesmo com arquivos diferentes',
    () async {
      await append(playlist('PL-one', 'Pasta', name: 'Vídeo alfa'));
      await append(
        playlist('PL-two', 'Pasta', video: 'aBcDeFg1235', name: 'Vídeo beta'),
      );
      await workspace.select(
        (await workspace.load()).rows.map((row) => row.id).toSet(),
      );
      final groups = await planner.previewBatch(
        (await workspace.load()).requests(defaultDestination: r'C:\Raiz'),
      );
      expect(
        groups
            .expand((group) => group.plans)
            .every(
              (plan) =>
                  plan.state == PlanState.conflict &&
                  plan.notice!.contains('outra playlist'),
            ),
        isTrue,
      );
      expect((await planner.confirmBatch(groups)).summary.blocked, 2);
    },
  );

  test(
    'migra um banco v6 preenchido e mantém tarefas, atestações, origens e preferências',
    () async {
      final before = MediaDatabase.open(
        file,
        migrations: mediaMigrations.take(6).toList(),
      );
      final db = before.connection;
      const preferred = ConversionPreferences(
        encoder: VideoEncoder.qsv,
        profile: PerformanceProfile.fast,
      );
      db.execute('INSERT INTO conversion_settings VALUES (?,?)', [
        1,
        preferred.encode(),
      ]);
      for (var index = 0; index < 50; index++) {
        final video = 'fixture${index.toString().padLeft(4, "0")}';
        db.execute('INSERT INTO videos(youtube_id,title) VALUES (?,?)', [
          video,
          'Registrado $index',
        ]);
        db.execute(
          '''
        INSERT INTO jobs(youtube_id, output_profile, output_format, quality, destination,
          destination_key, status, created_at, updated_at)
        VALUES (?,?,'mp4','original',?,?,'queued',1,1)
      ''',
          [
            video,
            const OutputProfile.video(VideoQuality.original).identity,
            r'C:\Legado',
            r'c:\legado',
          ],
        );
      }
      db.execute("UPDATE jobs SET status='succeeded' WHERE id=1");
      db.execute("INSERT INTO job_attempts VALUES (1,1,1,'succeeded',1,2)");
      db.execute(
        "INSERT INTO execution_runs(attempt_id,stage,updated_at) VALUES (1,'done',2)",
      );
      db.execute(
        "INSERT INTO execution_sources VALUES (1,'fixture0000','p','c:target','{}')",
      );
      db.execute(
        "INSERT INTO execution_encoders VALUES (1,1,'h264_qsv','intel','encoded',2)",
      );
      db.execute('INSERT INTO artifacts VALUES (1,1,?,12,480,NULL,2)', [
        r'C:\Legado\Registrado.mp4',
      ]);
      db.execute(
        'INSERT INTO artifact_attestations VALUES (1,?,?,3000,?,?,1)',
        ['file-id:fixture', 'a' * 64, 'h264', 'aac'],
      );
      db.execute("INSERT INTO artifact_path_owners VALUES ('c:target',1)");
      before.close();

      expect((await workspace.load()).rows, isEmpty);
      expect(
        (await SqliteExecutionRepository(file.path).tasks()),
        hasLength(50),
      );
      expect(await append(standalone), 1);
      final draft = (await workspace.load()).rows.single;
      final added = await planner.confirmBatch(
        await planner.previewBatch(
          (await workspace.load()).requests(defaultDestination: r'C:\Novo'),
        ),
      );
      final newJob = added.jobs[draft.id]!;
      expect(await workspace.remove(authorized: {newJob}), (
        removed: 50,
        protected: 1,
      ));
      expect((await workspace.load()).rows.single.jobId, newJob);
      expect((await workspace.load()).hiddenJobs, {
        for (var id = 1; id <= 50; id++) id,
      });
      final applied = MediaDatabase.open(file);
      expect(applied.versions.schemaVersion, mediaMigrations.last.version);
      expect(
        applied.connection
            .select('SELECT status FROM jobs WHERE id<=50 ORDER BY id')
            .map((row) => row['status']),
        ['succeeded', ...List.filled(49, 'queued')],
      );
      expect(
        applied.connection
            .select('SELECT physical_key,sha256 FROM artifact_attestations')
            .single['sha256'],
        'a' * 64,
      );
      expect(
        applied.connection
            .select('SELECT tracks FROM execution_sources')
            .single['tracks'],
        '{}',
      );
      expect(
        applied.connection
            .select('SELECT count(*) AS n FROM artifact_path_owners')
            .single['n'],
        1,
      );
      expect(
        applied.connection
            .select('SELECT preferences FROM conversion_settings')
            .single['preferences'],
        preferred.encode(),
      );
      expect(
        applied.connection
            .select(
              'SELECT authorized_conversion FROM planned_jobs WHERE job_id=?',
              [newJob],
            )
            .single
            .values
            .single,
        preferred.encode(),
      );
      applied.connection.execute(
        'UPDATE conversion_settings SET preferences=?',
        [const ConversionPreferences(encoder: VideoEncoder.cpu).encode()],
      );
      applied.close();

      final claim = await SqliteExecutionRepository(file.path).claim(newJob);
      expect(claim?.conversion.encoder, VideoEncoder.qsv);
      final library = SqliteDownloadLibrary(file.path);
      expect((await library.entries()).single.title, 'Registrado 0');
      expect((await library.attempts(1)).single.encoder, 'h264_qsv');
    },
  );

  test(
    'migração v8 preserva vínculos e reservas de um banco v7 preenchido',
    () async {
      final previous = MediaDatabase.open(
        file,
        migrations: mediaMigrations.take(7).toList(),
      );
      final db = previous.connection;
      db.execute(
        "INSERT INTO videos VALUES ('aBcDeFg1234','Legado','Canal',4000)",
      );
      db.execute("INSERT INTO playlists VALUES ('PL-v7','Aula')");
      db.execute("INSERT INTO playlist_items VALUES ('PL-v7',3,'aBcDeFg1234')");
      db.execute(
        "INSERT INTO jobs VALUES (77,'aBcDeFg1234','PL-v7',3,'[1]','mp4','original',?,?,'queued',1,1)",
        [r'C:\Aula', r'c:\aula'],
      );
      db.execute(
        "INSERT INTO workspace_rows(id,playlist_id,playlist_title,original_position,youtube_id,metadata,selected,job_id) VALUES (7,'PL-v7','Aula',3,'aBcDeFg1234','{\"availability\":\"available\"}',0,77)",
      );
      db.execute(
        "INSERT INTO workspace_folders VALUES ('PL-v7',?,'Pasta salva','none')",
        [r'C:\Aula'],
      );
      db.execute("INSERT INTO workspace_hidden_jobs VALUES (77)");
      db.execute(
        '''
      INSERT INTO planned_jobs(job_id,file_key,folder_key,options,conflict,original_title)
      VALUES (77,?,?,'{}','none','Legado')
      ''',
        [r'c:\aula\legado.mp4', r'c:\aula'],
      );
      previous.close();
      final migrated = MediaDatabase.open(file);
      try {
        final current = migrated.connection;
        expect(migrated.versions.schemaVersion, mediaMigrations.last.version);
        expect(
          current.select('PRAGMA integrity_check').single.values.single,
          'ok',
        );
        expect(current.select('PRAGMA foreign_key_check'), isEmpty);
        expect(current.select('PRAGMA foreign_keys').single.values.single, 1);
        expect(
          current
              .select('SELECT file_key FROM planned_jobs')
              .single
              .values
              .single,
          r'c:\aula\legado.mp4',
        );
      } finally {
        migrated.close();
      }
      final snapshot = await workspace.load();
      expect(snapshot.rows.single.id, 7);
      expect(snapshot.rows.single.jobId, 77);
      expect(snapshot.hiddenJobs, {77});
      expect(snapshot.folders['PL-v7']?.name, 'Pasta salva');
      final task = (await SqliteExecutionRepository(file.path).tasks()).single;
      expect((task.id, task.playlistId, task.position), (77, 'PL-v7', 3));
    },
  );

  test('precedência individual, playlist e global e remoção por ID', () async {
    await append(playlist('PL-a', 'Nome comum', name: 'Clipe A'));
    await append(
      playlist('PL-b', 'Nome comum', video: 'aBcDeFg1235', name: 'Clipe B'),
    );
    await append(standalone);
    final native = OutputOptions(
      profile: const OutputProfile.original(VideoQuality.high),
      subtitles: true,
    );
    final audio = OutputOptions(profile: OutputProfile.audio(192));
    await workspace.savePlaylistOutput('PL-a', native);
    var snapshot = await workspace.load();
    final first = snapshot.rows.first;
    expect(snapshot.outputFor(first).identity, native.identity);
    expect(snapshot.outputFor(snapshot.rows[1]).profile.format, 'mp4');
    await workspace.edit(
      first.id,
      output: audio,
      destination: null,
      decision: null,
      reuse: false,
    );
    snapshot = await workspace.load();
    expect(
      snapshot
          .requests(defaultDestination: r'C:\Destino', all: true)
          .first
          .global
          .identity,
      native.identity,
    );
    expect(snapshot.outputFor(snapshot.rows.first).identity, audio.identity);
    expect((await workspace.remove(group: (playlistId: 'PL-a'))).removed, 1);
    expect((await workspace.load()).rows.map((row) => row.playlistId), [
      'PL-b',
      null,
    ]);
  });

  test(
    'limpa 49 pendentes e reexpõe exatamente o plano existente na reconsulta',
    () async {
      final metadata = CatalogResult([
        for (var i = 1; i <= 49; i++)
          (
            position: i,
            video: VideoMetadata(
              id: 'fila${i.toString().padLeft(7, '0')}',
              title: 'Clipe $i',
            ),
          ),
      ]);
      final input = PlanningRequest(
        catalog: await catalog.saveMetadata(metadata),
        destination: WindowsPath.parse(r'C:\Raiz'),
        global: OutputOptions(),
        selected: {for (var i = 1; i <= 49; i++) i},
      );
      expect(
        (await planner.confirm(input, await planner.preview(input))).added,
        49,
      );
      final before = await catalog.queued();
      Iterable<Object> plans(List<QueuedPlan> records) =>
          records.map((plan) => (plan.id, plan.plannedFile?.value, plan.title));
      expect((await workspace.remove()), (removed: 49, protected: 0));
      expect((await workspace.load()).rows, isEmpty);
      expect(
        (await workspace.load()).hiddenJobs,
        before.map((job) => job.id).toSet(),
      );
      expect(plans(await catalog.queued()), plans(before));

      final video = metadata.items.first.video;
      expect(await append(CatalogResult([(position: 1, video: video)])), 1);
      final reopened = await SqliteWorkspaceRepository(file.path).load();
      final row = reopened.rows.single;
      expect(row.jobId, before.first.id);
      expect(row.selected, isFalse);
      expect(reopened.hiddenJobs, before.skip(1).map((job) => job.id).toSet());
      expect(reopened.requests(defaultDestination: r'C:\Raiz'), isEmpty);
      expect(
        (await SqliteExecutionRepository(file.path).tasks()).first.runnable,
        isTrue,
      );
      expect(plans(await catalog.queued()), plans(before));
    },
  );

  test(
    'limpeza mista protege lote autorizado, execução e publicação incerta',
    () async {
      await append(standalone);
      final draft = (await workspace.load()).rows.single;
      final registered = await planner.confirmBatch(
        await planner.previewBatch(
          (await workspace.load()).requests(defaultDestination: r'C:\Raiz'),
        ),
      );
      final authorized = registered.jobs[draft.id]!;
      await append(playlist('PL-limpeza', 'Playlist diferente'));
      final stored = MediaDatabase.open(file);
      final db = stored.connection;
      for (final (id, status) in [
        (2, 'downloading'),
        (3, 'interrupted'),
        (4, 'succeeded'),
        (5, 'failed'),
      ]) {
        db.execute(
          '''
        INSERT INTO jobs(id,youtube_id,output_profile,output_format,quality,destination,
          destination_key,status,created_at,updated_at)
        VALUES (?,?,'original','mp4','original',?,?,?,1,1)
      ''',
          [
            id,
            standalone.items.single.video.id,
            'C:\\Area$id',
            'c:\\area$id',
            status,
          ],
        );
      }
      db.execute("INSERT INTO job_attempts VALUES (20,3,1,'interrupted',1,2)");
      db.execute(
        "INSERT INTO execution_runs(attempt_id,stage,intent,updated_at) VALUES (20,'blocked','{}',2)",
      );
      final published = File(p.join(root.path, 'publicado.mp4'));
      await published.writeAsString('arquivo sintético preservado');
      db.execute(
        'INSERT INTO artifacts(job_id,path,bytes,height,created_at) VALUES (4,?,?,480,2)',
        [published.path, await published.length()],
      );
      stored.close();

      expect(await workspace.remove(authorized: {authorized}), (
        removed: 3,
        protected: 3,
      ));
      final snapshot = await workspace.load();
      expect(snapshot.rows.single.jobId, authorized);
      expect(snapshot.hiddenJobs, {4, 5});
      expect(
        (await SqliteExecutionRepository(file.path).tasks()),
        hasLength(5),
      );
      expect(
        (await SqliteDownloadLibrary(file.path).entries()).single.jobId,
        4,
      );
      expect(await published.readAsString(), 'arquivo sintético preservado');
    },
  );

  test(
    'substituição só é registrada para a observação explícita e atual',
    () async {
      await append(standalone);
      final path = File(p.join(root.path, 'Vídeo individual.mp4'));
      await path.writeAsString('alvo original');
      final realPlanner = DownloadPlanner(
        catalog,
        const WindowsPlanningPaths(),
        const _Validator(),
      );
      final row = (await workspace.load()).rows.single;
      const replace = (choice: ConflictChoice.replace, name: null);
      await workspace.edit(
        row.id,
        output: null,
        destination: null,
        decision: replace,
        reuse: false,
      );
      final snapshot = await workspace.load();
      final initial = await realPlanner.previewBatch(
        snapshot.requests(defaultDestination: root.path),
        observeReplacements: true,
      );
      final conflict = initial.single.plans.single;
      expect(conflict.state, PlanState.conflict);
      expect(conflict.replacementStamp, isNotNull);
      expect((await realPlanner.confirmBatch(initial)).jobs, isEmpty);

      final requests = snapshot.requests(
        defaultDestination: root.path,
        replacements: {
          row.id: (
            file: conflict.file!.identity,
            fileKey: conflict.fileKey!,
            stamp: conflict.replacementStamp!,
          ),
        },
      );
      final reviewed = await realPlanner.previewBatch(requests);
      expect(registrable(reviewed.single.plans.single.state), isTrue);
      await path.writeAsString('alvo modificado');
      expect((await realPlanner.confirmBatch(reviewed)).jobs, isEmpty);
      expect(await path.readAsString(), 'alvo modificado');
      expect(await catalog.queued(), isEmpty);
    },
    skip: !Platform.isWindows,
  );

  test('limpar e reconsultar conserva duplicidade histórica', () async {
    await append(standalone);
    final groups = await planner.previewBatch(
      (await workspace.load()).requests(defaultDestination: r'C:\Raiz'),
    );
    final first = await planner.confirmBatch(groups);
    final db = MediaDatabase.open(file);
    final job = first.jobs.values.single;
    db.connection.execute("UPDATE jobs SET status='succeeded' WHERE id=?", [
      job,
    ]);
    db.connection.execute(
      'INSERT INTO artifacts(job_id,path,bytes,height,created_at) VALUES (?,?,12,480,2)',
      [job, r'C:\Raiz\Vídeo individual.mp4'],
    );
    db.close();
    await workspace.remove();
    expect((await workspace.load()).rows, isEmpty);
    expect((await workspace.load()).hiddenJobs, {job});
    expect(await append(standalone), 1);
    final review = await planner.previewBatch(
      (await workspace.load()).requests(defaultDestination: r'C:\Raiz'),
    );
    expect(review.single.plans.single.state, PlanState.valid);
    expect((await planner.confirmBatch(review)).jobs, isEmpty);
    expect((await SqliteDownloadLibrary(file.path).entries()), hasLength(1));
  });

  test(
    'biblioteca confere presença, alteração e substituição física',
    () async {
      final path = File(p.join(root.path, 'Validação.mp4'));
      await path.writeAsString('amostra local verificada');
      final stamp = (await observeArtifact(WindowsPath.parse(path.path)))!;
      final LibraryFile registered = (
        path: path.path,
        format: 'mp4',
        bytes: stamp.bytes,
        physicalKey: stamp.physicalKey,
        sha256: stamp.sha256,
        superseded: false,
      );
      expect(await inspectLibraryFile(registered), LibraryFileState.available);
      await path.writeAsString('amostra local alterada');
      expect(await inspectLibraryFile(registered), LibraryFileState.changed);
      await path.rename(p.join(root.path, 'Arquivo anterior.mp4'));
      expect(await inspectLibraryFile(registered), LibraryFileState.missing);
      await path.writeAsString('amostra local verificada');
      expect(await inspectLibraryFile(registered), LibraryFileState.replaced);
      expect(
        await inspectLibraryFile((
          path: path.path,
          format: 'mp4',
          bytes: stamp.bytes,
          physicalKey: null,
          sha256: null,
          superseded: false,
        )),
        LibraryFileState.unknown,
      );
    },
    skip: !Platform.isWindows,
  );

  for (final extension in ['mp4', 'mp3', 'webm', 'mkv']) {
    test(
      'biblioteca reconhece $extension e bloqueia abertura após troca de identidade',
      () async {
        await catalog.saveMetadata(standalone);
        final media = File(p.join(root.path, 'Mídia validada.$extension'));
        await media.writeAsString(
          'conteúdo sintético para verificar a guarda NTFS',
        );
        final stamp = (await observeArtifact(WindowsPath.parse(media.path)))!;
        final database = MediaDatabase.open(file);
        try {
          final mode = extension == 'mp4' || extension == 'mp3'
              ? extension
              : 'original';
          await workspace.append(standalone);
          database.connection.execute(
            '''
          INSERT INTO jobs(id,youtube_id,output_profile,output_format,quality,
            destination,destination_key,status,created_at,updated_at)
          VALUES (22,'aBcDeFg1234','original-fixture',?,'original',
            ?,?,'succeeded',1,1)
          ''',
            [mode, root.path, WindowsPath.parse(root.path).identity],
          );
          database.connection.execute(
            'INSERT INTO artifacts(id,job_id,path,bytes,height,created_at) VALUES (22,22,?,?,480,2)',
            [media.path, stamp.bytes],
          );
          database.connection.execute(
            "INSERT INTO artifact_attestations VALUES (22,?,?,3000,'vp9','opus',1)",
            [stamp.physicalKey, stamp.sha256],
          );
          database.connection.execute(
            'INSERT INTO artifact_path_owners VALUES (?,22)',
            [WindowsPath.parse(media.path).identity],
          );
          database.connection.execute(
            'UPDATE workspace_rows SET job_id=22,selected=0',
          );
        } finally {
          database.close();
        }
        final entry = (await SqliteDownloadLibrary(file.path).entries()).single;
        expect(
          (entry.mode, entry.file.format, entry.videoCodec, entry.audioCodec),
          (
            extension == 'mp4' || extension == 'mp3' ? extension : 'original',
            extension,
            'vp9',
            'opus',
          ),
        );
        expect(
          await inspectLibraryFile(entry.file),
          LibraryFileState.available,
        );
        final mismatch = (
          path: media.path,
          format: extension == 'mkv' ? 'webm' : 'mkv',
          bytes: stamp.bytes,
          physicalKey: stamp.physicalKey,
          sha256: stamp.sha256,
          superseded: false,
        );
        expect(
          await inspectLibraryFile(mismatch, open: true),
          LibraryFileState.unknown,
        );
        await media.writeAsString('conteúdo adulterado após a publicação');
        final sync = SqliteMediaMaintenance(file.path);
        expect((await sync.synchronize()).removed, 0);
        expect(
          await inspectLibraryFile(entry.file, open: true),
          LibraryFileState.changed,
        );
        await media.rename(p.join(root.path, 'Mídia anterior.$extension'));
        await media.writeAsString(
          'conteúdo sintético para verificar a guarda NTFS',
        );
        expect(
          await inspectLibraryFile(entry.file, open: true),
          LibraryFileState.replaced,
        );
        expect((await sync.synchronize()).removed, 0);
        await media.delete();
        final lock = File(
          p.join(root.path, 'execution.lock'),
        ).openSync(mode: FileMode.append);
        try {
          lock.lockSync(FileLock.exclusive, 0, 1);
          expect((await sync.synchronize()).busy, isTrue);
          expect(
            (await SqliteDownloadLibrary(file.path).entries()).single.id,
            22,
          );
        } finally {
          lock.closeSync();
        }
        expect((await sync.synchronize()).removed, 1);
        expect(await SqliteDownloadLibrary(file.path).entries(), isEmpty);
        expect(
          (await SqliteDownloadLibrary(
            file.path,
          ).entries(inactive: true)).single.id,
          22,
        );
        final snapshot = await workspace.load();
        expect(snapshot.rows.single.jobId, isNull);
        expect(snapshot.redownload, {snapshot.rows.single.id});
        expect(
          File(p.join(root.path, 'Mídia anterior.$extension')).existsSync(),
          isTrue,
        );
      },
      skip: !Platform.isWindows,
    );
  }

  test(
    'sincroniza biblioteca extensa e conserva registros de outro volume',
    () async {
      await catalog.saveMetadata(standalone);
      final retained = File(p.join(root.path, 'Mídia disponível.mp4'));
      await retained.writeAsString('mídia sintética');
      final stamp = (await observeArtifact(WindowsPath.parse(retained.path)))!;
      final replacedVolumeKey =
          '${stamp.physicalKey.startsWith('file-id:0') ? 'file-id:1' : 'file-id:0'}${stamp.physicalKey.substring(9)}';
      expect(
        inspectPublishedPresence(
          retained.path,
          replacedVolumeKey,
          (state) => state,
        ),
        LibraryFileState.unavailable,
      );
      final database = MediaDatabase.open(file);
      try {
        database.transaction(() {
          for (var id = 1; id <= 500; id++) {
            final path = id == 1
                ? retained.path
                : p.join(root.path, 'Mídia $id.mp4');
            database.connection.execute(
              """
            INSERT INTO jobs(id,youtube_id,output_profile,output_format,quality,
              destination,destination_key,status,created_at,updated_at)
            VALUES (?,'aBcDeFg1234','stock','mp4','original',?,?,'succeeded',1,1)
            """,
              [id, root.path, WindowsPath.parse(root.path).identity],
            );
            database.connection.execute(
              'INSERT INTO artifacts(id,job_id,path,bytes,created_at) VALUES (?,?,?,?,2)',
              [id, id, path, stamp.bytes],
            );
            database.connection.execute(
              "INSERT INTO artifact_attestations VALUES (?,?,?,3000,'h264','aac',1)",
              [
                id,
                id.isEven ? replacedVolumeKey : stamp.physicalKey,
                stamp.sha256,
              ],
            );
            database.connection.execute(
              'INSERT INTO artifact_path_owners VALUES (?,?)',
              [WindowsPath.parse(path).identity, id],
            );
          }
        });
        final stopwatch = Stopwatch()..start();
        expect(await SqliteMediaMaintenance(file.path).synchronize(), (
          verified: 500,
          available: 1,
          removed: 249,
          busy: false,
        ));
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 30)));
        final stored = SqliteDownloadLibrary(file.path);
        expect(await stored.entries(), hasLength(251));
        expect(await stored.entries(inactive: true), hasLength(249));
        expect(await retained.readAsString(), 'mídia sintética');
        expect(database.connection.select('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        database.close();
      }
    },
    skip: !Platform.isWindows,
  );
}

final class _Validator implements MediaValidation {
  const _Validator();
  @override
  Future<ArtifactValidity> verify(PlannedHistory history) async =>
      ArtifactValidity.valid;
}

final class _Paths implements PlanningPaths {
  const _Paths();
  @override
  Future<(WindowsPath, String)> directory(
    WindowsPath root,
    String? folder,
  ) async {
    final target = folder == null
        ? root
        : WindowsPath.parse(p.windows.join(root.value, folder));
    return (target, target.identity);
  }

  @override
  Future<PlannedPath> file(
    WindowsPath root,
    String? folder,
    String stem,
    String extension, {
    bool explicit = false,
  }) async {
    final (directory, key) = await this.directory(root, folder);
    final file = WindowsPath.parse(
      p.windows.join(directory.value, '$stem.$extension'),
    );
    return (
      directory: directory,
      file: file,
      directoryKey: key,
      fileKey: file.identity,
      physicalFileKey: null,
      fileExists: false,
      adjusted: false,
    );
  }
}
