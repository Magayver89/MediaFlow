import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_access_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_authorized_queue.dart';
import 'package:mediaflow/data/sqlite/sqlite_media_maintenance.dart';
import 'package:mediaflow/data/sqlite/sqlite_workspace_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_download_library.dart';
import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_job_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_subtitle_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/catalog/native_output.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/execution/authorized_queue.dart';
import 'package:mediaflow/domain/execution/partial_transfer.dart';
import 'package:mediaflow/domain/infrastructure/access_configuration.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/domain/persistence/download_library.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/execution/media_publication_recovery.dart';
import 'package:mediaflow/services/execution/subtitle_service.dart';
import 'package:mediaflow/services/execution/batch_scheduler.dart';
import 'package:mediaflow/services/execution/verified_partial_transfer.dart';
import 'package:mediaflow/services/execution/encoder_diagnostics.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/windows_reference_vault.dart';
import 'package:mediaflow/services/infrastructure/youtube_access.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

import '../support/execution_fakes.dart';

final class _SubtitleMetadata implements MetadataService {
  int calls = 0;

  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  ) async {
    calls++;
    return CatalogResult([
      (
        position: 1,
        video: VideoMetadata(id: link.videoId, officialLanguages: ['pt-BR']),
      ),
    ]);
  }
}

final class _FixturePartial implements VerifiedPartialTransfer {
  _FixturePartial(this.onPartial);
  final void Function() onPartial;
  final offsets = <int>[];
  @override
  Future<void> transfer(
    WindowsStage stage,
    RemoteRepresentation origin,
    WindowsPath incomplete,
    WindowsPath output,
    ArtifactStamp? proof,
    ProcessCancellation signal,
    void Function(int, int) progress,
    void Function(ArtifactStamp) onInterrupted,
  ) async {
    offsets.add(proof?.bytes ?? 0);
    Stream<List<int>> chunks() async* {
      if (proof == null) {
        yield List.filled(20, 65);
        final stopped = Completer<void>();
        final detach = signal.listen(stopped.complete);
        try {
          await stopped.future;
        } finally {
          detach();
        }
      } else {
        yield List.filled(origin.length - proof.bytes, 65);
      }
    }

    await stage.appendVerifiedTransfer(
      incomplete,
      output,
      proof,
      chunks(),
      origin.length,
      signal,
      (done, total) {
        if (done == 20) onPartial();
        progress(done, total);
      },
      onInterrupted,
    );
  }
}

void main() {
  late Directory scratch;
  late WindowsPath destination;
  late String database;
  late SqliteCatalogRepository library;
  late SqliteExecutionRepository repository;
  late ExecutionPipeline pipeline;
  late ExecutionPipeline persistent;
  late FixtureMediaRunner runner;
  late DownloadPlanner planner;
  late int gpuInventoryCalls;

  String videoId(int number) => 'fila${number.toString().padLeft(7, '0')}';

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('mediaflow-pipeline-test-');
    addTearDown(() => scratch.delete(recursive: true));
    final folder = await Directory(p.join(scratch.path, 'destino')).create();
    destination = WindowsPath.parse(folder.path);
    database = p.join(scratch.path, 'mediaflow.db');
    library = SqliteCatalogRepository(database);
    repository = SqliteExecutionRepository(database);
    runner = FixtureMediaRunner();
    gpuInventoryCalls = 0;
    final engineDirectory = await Directory(
      p.join(scratch.path, 'engines'),
    ).create();
    for (final tool in ['ffmpeg.exe', 'ffprobe.exe']) {
      await File(
        p.join(engineDirectory.path, tool),
      ).writeAsString('motor simulado');
    }
    final settings = FixtureEngineSettings(directory: engineDirectory.path);
    final engines = EngineManager(runner, FixtureEngineFiles());
    pipeline = ExecutionPipeline(
      repository,
      settings,
      engines,
      runner,
      p.join(scratch.path, 'execution.lock'),
      encoderDiagnostics: EncoderDiagnostics(
        runner,
        inventory: (_) async {
          gpuInventoryCalls++;
          return const [
            (
              vendor: '10de',
              model: 'GPU de teste',
              driver: 'fixture',
              kind: 'Dedicada',
              pciModel: null,
              hardwareId: 'PCI:fixture',
            ),
          ];
        },
      ),
    );
    persistent = ExecutionPipeline(
      repository,
      settings,
      engines,
      runner,
      p.join(scratch.path, 'execution.lock'),
      queue: SqliteAuthorizedQueue(database),
    );
    planner = DownloadPlanner(
      library,
      const WindowsPlanningPaths(),
      LocalMediaValidation(settings, engines, runner),
    );
  });

  test(
    'reutiliza a sonda e invalida quando driver, perfil ou motor mudam',
    () async {
      var driver = 'fixture-1';
      runner.hardwareListed = true;
      final diagnostics = EncoderDiagnostics(
        runner,
        inventory: (_) async => [
          (
            vendor: '10de',
            model: 'GPU de teste',
            driver: driver,
            kind: 'Dedicada',
            pciModel: null,
            hardwareId: 'PCI:fixture',
          ),
        ],
      );
      final ffmpeg = WindowsPath.parse(
        p.join(scratch.path, 'engines', 'ffmpeg.exe'),
      );
      final ffprobe = WindowsPath.parse(
        p.join(scratch.path, 'engines', 'ffprobe.exe'),
      );
      Future<void> probe(PerformanceProfile profile) async {
        await diagnostics.forConversion(
          ffmpeg,
          ffprobe,
          ProcessCancellation(),
          profile: profile,
          width: 640,
          height: 360,
        );
      }

      int diagnosticsCalls() => runner.requests
          .where((r) => r.arguments.contains('-encoders'))
          .length;
      await probe(PerformanceProfile.balanced);
      await probe(PerformanceProfile.balanced);
      expect(diagnosticsCalls(), 1);
      driver = 'fixture-2';
      await probe(PerformanceProfile.balanced);
      await probe(PerformanceProfile.fast);
      await File(ffprobe.value).writeAsString('outro motor simulado');
      await probe(PerformanceProfile.fast);
      expect(diagnosticsCalls(), 4);
    },
  );

  Future<int> plan(
    String id,
    String title, {
    bool subtitles = false,
    bool replace = false,
    WindowsPath? folder,
    bool reuse = false,
    OutputProfile profile = const OutputProfile.video(VideoQuality.original),
  }) async {
    final data = await library.saveMetadata(
      CatalogResult([
        (
          position: 1,
          video: VideoMetadata(
            id: id,
            title: title,
            availability: Availability.available,
            native: profile.format == 'original'
                ? NativeCatalog.fromYoutube(runner.formats)
                : null,
          ),
        ),
      ]),
    );
    final request = PlanningRequest(
      catalog: data,
      destination: folder ?? destination,
      global: OutputOptions(subtitles: subtitles, profile: profile),
      selected: {1},
      decisions: replace
          ? {1: (choice: ConflictChoice.replace, name: null)}
          : {},
      reuse: reuse ? {1} : {},
    );
    expect(
      (await planner.confirm(request, await planner.preview(request))).added,
      1,
    );
    return (await repository.tasks()).last.id;
  }

  Future<List<ExecutionResult>> run(
    List<int> ids, {
    bool keep = true,
    ProcessCancellation? stop,
    void Function(ExecutionProgress)? progress,
    int? retryAttempt,
  }) => pipeline.run(
    ids,
    stop ?? ProcessCancellation(),
    keepOriginal: keep,
    onProgress: progress ?? (_) {},
    onChange: () {},
    retryAttempt: retryAttempt,
  );

  const original = OutputProfile.original(VideoQuality.original);

  Future<List<int>> playlistJobs(int count, {int? selected}) async {
    final metadata = await library.saveMetadata(
      CatalogResult(
        [
          for (var n = 1; n <= count; n++)
            (
              position: n,
              video: VideoMetadata(
                id: videoId(n),
                title: 'Material de teste $n',
                native: NativeCatalog.fromYoutube(runner.formats),
              ),
            ),
        ],
        playlistId: 'PL-fila',
        title: 'Playlist de teste',
      ),
    );
    final request = PlanningRequest(
      catalog: metadata,
      destination: destination,
      global: OutputOptions(profile: original),
      selected: {for (var n = 1; n <= (selected ?? count); n++) n},
    );
    final batch = await planner.confirmBatch(
      await planner.previewBatch([request]),
    );
    expect(batch.summary.added, selected ?? count);
    return batch.jobs.values.toList();
  }

  Future<List<ExecutionResult>> runQueue(List<int> ids) => persistent.run(
    ids,
    ProcessCancellation(),
    keepOriginal: false,
    onProgress: (_) {},
    onChange: () {},
  );

  Future<int> uncertainPublication(
    String id, {
    required bool authorized,
  }) async {
    final job = await plan(id, 'Publicação incerta');
    void changeTrigger(String sql) {
      final db = MediaDatabase.open(File(database));
      try {
        db.connection.execute(sql);
      } finally {
        db.close();
      }
    }

    changeTrigger('''
      CREATE TRIGGER uncertain_confirmation BEFORE INSERT ON artifact_attestations
      BEGIN SELECT RAISE(ABORT, 'confirmação interrompida'); END
    ''');
    try {
      final outcome = authorized ? await runQueue([job]) : await run([job]);
      expect(outcome.single.issue, ExecutionIssue.database);
    } finally {
      changeTrigger('DROP TRIGGER uncertain_confirmation');
    }
    return job;
  }

  const uncertain = TypeMatcher<ExecutionFailure>();
  final publicationBlocked = throwsA(
    uncertain.having((e) => e.issue, 'issue', ExecutionIssue.uncertain),
  );

  Future<ExecutionTask> makeAmbiguous(int job) async {
    final task = (await repository.tasks()).singleWhere(
      (task) => task.id == job,
    );
    await File(
      task.plannedPath!,
    ).writeAsString('arquivo de identidade desconhecida', flush: true);
    return task;
  }

  Future<List<ExecutionResult>> resumeQueue(int id, {Set<int>? only}) =>
      persistent.resume(
        id,
        ProcessCancellation(),
        onProgress: (_) {},
        onChange: () {},
        control: BatchControl(),
        only: only,
      );

  test(
    'P05-R1 impede lote B com publicação ambígua no lote A',
    () async {
      final owner = await uncertainPublication(videoId(1), authorized: true);
      final original = await makeAmbiguous(owner);
      final media = File(original.plannedPath!);
      final other = await plan(videoId(2), 'Lote independente');
      final last = await plan(videoId(3), 'Segundo item autorizado');
      runner.requests.clear();
      await expectLater(runQueue([other, last]), publicationBlocked);
      final queue = SqliteAuthorizedQueue(database);
      final batches = await queue.pendingBatches();
      expect(batches.single.pending, [other, last]);
      await expectLater(resumeQueue(batches.single.id), publicationBlocked);
      await expectLater(
        resumeQueue(batches.single.id, only: {last}),
        publicationBlocked,
      );
      await expectLater(queue.begin(batches.single.id), publicationBlocked);
      expect(runner.requests, isEmpty);
      expect(await media.readAsString(), 'arquivo de identidade desconhecida');
      expect(
        await File(p.join(original.stagingPath!, 'origem.input')).exists(),
        isTrue,
      );
      final db = MediaDatabase.open(File(database));
      try {
        expect(
          db.connection
              .select(
                'SELECT job_id FROM authorized_batch_jobs ORDER BY job_id',
              )
              .map((m) => m['job_id']),
          [owner, other, last],
        );
        expect(
          db.connection
              .select('SELECT intent FROM execution_runs')
              .single['intent'],
          isNotNull,
        );
      } finally {
        db.close();
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'P05-R1 suspende o próprio lote e a execução direta de um vídeo',
    () async {
      final owner = await uncertainPublication(videoId(1), authorized: true);
      await makeAmbiguous(owner);
      final queue = SqliteAuthorizedQueue(database);
      final id = (await queue.latestGroups()).single.batchId;
      final one = await plan(videoId(2), 'Vídeo individual');
      runner.requests.clear();
      await expectLater(resumeQueue(id), publicationBlocked);
      var formatRequests = 0;
      await expectLater(
        persistent.prepareDispatch(() async => formatRequests++),
        publicationBlocked,
      );
      expect(formatRequests, 0);
      await expectLater(runQueue([one]), publicationBlocked);
      expect(runner.requests, isEmpty);
      expect((await queue.pendingBatches()).single.pending, [one]);
    },
    skip: !Platform.isWindows,
  );

  test(
    'P05-R1 protege o reprocessamento elegível e suas origens',
    () async {
      final one = await plan(videoId(1), 'Reprocessamento');
      runner.separate = true;
      runner.conversionError = 'falha controlada de conversão';
      expect((await run([one])).single.issue, ExecutionIssue.conversion);
      final failed = (await repository.tasks()).single;
      expect(failed.retryAttempt, isNotNull);
      final origin = File(p.join(failed.stagingPath!, 'origem.input'));
      final bytes = await origin.readAsBytes();
      runner.conversionError = null;
      final owner = await uncertainPublication(videoId(2), authorized: true);
      await makeAmbiguous(owner);
      runner.requests.clear();
      await expectLater(
        persistent.run(
          [one],
          ProcessCancellation(),
          keepOriginal: true,
          onProgress: (_) {},
          onChange: () {},
          retryAttempt: failed.retryAttempt,
          control: BatchControl(),
        ),
        publicationBlocked,
      );
      expect(runner.requests, isEmpty);
      expect(await origin.readAsBytes(), bytes);
      expect(
        (await repository.tasks()).first.retryAttempt,
        failed.retryAttempt,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'P05-R1 preserva intenção sem provas de um banco v9 sem lote',
    () async {
      final legacy = MediaDatabase.open(
        File(database),
        migrations: mediaMigrations.take(9).toList(),
      );
      final target = File(p.join(destination.value, 'Arquivo legado.mp4'));
      await target.writeAsString('arquivo legado desconhecido');
      final receipt = jsonEncode({'target': target.path});
      try {
        final db = legacy.connection;
        db.execute(
          "INSERT INTO videos(youtube_id,title) VALUES (?, 'Arquivo legado')",
          [videoId(1)],
        );
        db.execute(
          '''
        INSERT INTO jobs(id,youtube_id,output_profile,output_format,quality,destination,destination_key,status,created_at,updated_at)
        VALUES (1,?,'mp4','mp4','original',?,?,'validating',1,1)
      ''',
          [videoId(1), destination.value, destination.identity],
        );
        db.execute(
          "INSERT INTO job_attempts(id,job_id,number,status,started_at) VALUES (1,1,1,'downloading',1)",
        );
        db.execute(
          "INSERT INTO execution_runs(attempt_id,stage,intent,updated_at) VALUES (1,'publishing',?,1)",
          [receipt],
        );
      } finally {
        legacy.close();
      }
      final other = await plan(videoId(2), 'Tarefa após migração');
      runner.requests.clear();
      await expectLater(runQueue([other]), publicationBlocked);
      expect(runner.requests, isEmpty);
      expect(await target.readAsString(), 'arquivo legado desconhecido');
      final migrated = MediaDatabase.open(File(database));
      try {
        expect(migrated.versions.schemaVersion, mediaMigrations.last.version);
        expect(
          migrated.connection
              .select('SELECT intent FROM execution_runs')
              .single['intent'],
          receipt,
        );
        expect(
          migrated.connection
              .select('SELECT job_id FROM authorized_batch_jobs')
              .single['job_id'],
          other,
        );
      } finally {
        migrated.close();
      }
    },
    skip: !Platform.isWindows,
  );

  for (final authorized in [true, false]) {
    test(
      'P05-R1 reconcilia mídia comprovada ${authorized ? 'do lote' : 'sem lote'} e só despacha sob comando',
      () async {
        final owner = await uncertainPublication(
          videoId(1),
          authorized: authorized,
        );
        final original = (await repository.tasks()).single;
        final target = File(original.plannedPath!);
        final bytes = await target.readAsBytes();
        final other = await plan(videoId(2), 'Lote aguardando validação');
        final queue = SqliteAuthorizedQueue(database);
        final pending = await queue.authorize(
          [other],
          true,
          const ConversionPreferences(),
        );
        runner.requests.clear();
        expect(await persistent.recover(), isTrue);
        expect(
          runner.requests.map(
            (request) => p.basename(request.executable.value),
          ),
          ['ffprobe.exe'],
        );
        expect((await repository.tasks()).first.stage, ExecutionStage.done);
        expect((await repository.tasks()).last.stage, ExecutionStage.waiting);
        expect(await target.readAsBytes(), bytes);
        expect((await queue.pendingBatches()).single.pending, [other]);
        final result = await resumeQueue(pending.id);
        expect(result.single.stage, ExecutionStage.done);
        expect((await repository.tasks()).map((task) => task.id), [
          owner,
          other,
        ]);
      },
      skip: !Platform.isWindows,
    );
  }

  for (final subtitleIntent in [false, true]) {
    test(
      'P05-R1 bloqueia operações de legenda quando ${subtitleIntent ? 'a faixa' : 'a mídia'} está incerta',
      () async {
        final good = await plan(videoId(1), 'Mídia local verificada');
        expect((await run([good])).single.stage, ExecutionStage.done);
        final entry = (await SqliteDownloadLibrary(database).entries()).single;
        if (subtitleIntent) {
          final db = MediaDatabase.open(File(database));
          try {
            db.connection.execute(
              '''
            INSERT INTO subtitle_attempts(youtube_id,format,mode,destination,intent,state,created_at,updated_at)
            VALUES (?,'srt','separate',?,'{}','publishing',1,1)
          ''',
              [entry.videoId, destination.value],
            );
          } finally {
            db.close();
          }
        } else {
          await makeAmbiguous(
            await uncertainPublication(videoId(2), authorized: true),
          );
        }
        final metadata = _SubtitleMetadata();
        final settings = FixtureEngineSettings();
        final engines = EngineManager(runner, FixtureEngineFiles());
        final lockPath = p.join(scratch.path, 'execution.lock');
        final queue = SqliteAuthorizedQueue(database);
        final service = SubtitleService(
          SqliteSubtitleRepository(database),
          metadata,
          settings,
          engines,
          runner,
          lockPath,
          mediaRecovery: MediaPublicationRecovery(
            queue,
            repository,
            settings,
            engines,
            runner,
            const WindowsPublication(),
          ),
        );
        final options = OutputOptions(
          subtitles: true,
          subtitleMode: SubtitleMode.embedded,
        );
        Future<SubtitleResult> download() => service.downloadOnly(
          videoId: entry.videoId,
          title: entry.title,
          destination: destination,
          options: options,
          signal: ProcessCancellation(),
        );
        runner.requests.clear();
        final lock = await File(lockPath).open(mode: FileMode.append);
        try {
          await lock.lock(FileLock.exclusive, 0, 1);
          await expectLater(
            download(),
            throwsA(
              uncertain.having((e) => e.issue, 'issue', ExecutionIssue.busy),
            ),
          );
        } finally {
          await lock.close();
        }
        await expectLater(
          service.available(entry.videoId, ProcessCancellation()),
          publicationBlocked,
        );
        await expectLater(download(), publicationBlocked);
        await expectLater(
          service.embedExisting(entry, options, ProcessCancellation()),
          publicationBlocked,
        );
        final next = await plan(videoId(3), 'Mídia de outro lote');
        await expectLater(runQueue([next]), publicationBlocked);
        expect(metadata.calls, 0);
        expect(runner.requests, isEmpty);
        if (subtitleIntent) {
          expect(
            (await SqliteSubtitleRepository(database).entries()).single.state,
            'interrupted',
          );
        }
      },
      skip: !Platform.isWindows,
    );
  }

  test(
    'lote sequencial de 50 conclui sem selecionar novamente e exclui o item desmarcado',
    () async {
      final ids = await playlistJobs(51, selected: 50);
      final done = await runQueue(ids);
      expect(done, hasLength(50));
      expect(
        done.every((result) => result.stage == ExecutionStage.done),
        isTrue,
      );
      final requests = runner.requests.where(
        (r) => r.arguments.contains('--format'),
      );
      expect(
        requests.map((r) => Uri.parse(r.arguments.last).queryParameters['v']),
        [for (var n = 1; n <= 50; n++) videoId(n)],
      );
      expect(await persistent.pendingBatches(), isEmpty);
      expect(
        await Directory(
          p.join(destination.value, 'Playlist de teste'),
        ).list().where((item) => item is Directory).isEmpty,
        isTrue,
      );
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    '429 no quinto de 50 pula o vídeo uma única vez e conclui os demais',
    () async {
      final ids = await playlistJobs(50);
      runner.throttledVideos.add(videoId(5));
      final result = await runQueue(ids);
      expect(result, hasLength(50));
      expect(result[4], (
        stage: ExecutionStage.blocked,
        issue: ExecutionIssue.rateLimit,
      ));
      expect(
        result.where((item) => item.stage == ExecutionStage.done),
        hasLength(49),
      );
      final queries = runner.requests.where(
        (request) => request.arguments.contains('--dump-single-json'),
      );
      expect(
        queries.map(
          (request) => Uri.parse(request.arguments.last).queryParameters['v'],
        ),
        [for (var n = 1; n <= 50; n++) videoId(n)],
      );
      expect(
        (await repository.tasks())
            .singleWhere((task) => task.id == ids[4])
            .issue,
        ExecutionIssue.rateLimit,
      );
      expect(await SqliteAuthorizedQueue(database).pendingBatches(), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'autenticação no quinto de 50 conserva 45 e retoma após autorização',
    () async {
      final ids = await playlistJobs(50);
      runner.authenticatedVideos.add(videoId(5));
      final result = await runQueue(ids);
      expect(result, hasLength(5));
      expect(result.last.issue, ExecutionIssue.authentication);
      final before = runner.requests
          .where((r) => r.arguments.contains('--dump-single-json'))
          .length;
      expect(before, 5);
      final reopened = SqliteAuthorizedQueue(database);
      final waiting = (await reopened.pendingBatches()).single;
      expect(waiting.pending, ids.skip(5));
      expect(waiting.issue, ExecutionIssue.authentication);
      expect(await SqliteWorkspaceRepository(database).remove(), (
        removed: 5,
        protected: 45,
      ));
      runner.throttledVideos.add(videoId(6));
      runner.unavailableVideos.add(videoId(7));
      final resumed = await persistent.resume(
        waiting.id,
        ProcessCancellation(),
        onProgress: (_) {},
        onChange: () {},
      );
      expect(resumed, hasLength(45));
      expect(resumed[0].issue, ExecutionIssue.rateLimit);
      expect(resumed[1].issue, ExecutionIssue.unavailable);
      expect(
        resumed.skip(2).every((item) => item.stage == ExecutionStage.done),
        isTrue,
      );
      expect(await reopened.pendingBatches(), isEmpty);
      final tasks = await repository.tasks();
      expect(
        tasks.where((task) => task.stage == ExecutionStage.done),
        hasLength(47),
      );
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  test(
    'cancelamento conserva a identificação pendente e outro lote não toma seus IDs',
    () async {
      final ids = await playlistJobs(3);
      final cancel = ProcessCancellation()..cancel();
      expect(
        await persistent.run(
          ids,
          cancel,
          keepOriginal: false,
          onProgress: (_) {},
          onChange: () {},
        ),
        isEmpty,
      );
      final pending = (await persistent.pendingBatches()).single;
      expect(pending.pending, ids);
      expect(pending.issue, ExecutionIssue.cancelled);
      expect(runQueue(ids), throwsA(isA<ExecutionFailure>()));
      expect(runner.requests, isEmpty);
    },
  );

  test(
    'P06-R2 suspende o lote antes de iniciar motores se a pasta Firefox mudou',
    () async {
      final ids = await playlistJobs(3);
      final profiles = await Directory(
        p.join(scratch.path, 'Profiles'),
      ).create();
      final profile = await Directory(
        p.join(profiles.path, 'autorizado'),
      ).create();
      final access = YoutubeAccess(
        SqliteAccessRepository(database),
        const WindowsReferenceVault(),
        WindowsPath.parse(profiles.path),
      );
      Future<void> createDatabase(Directory source) async {
        await File(
          p.join(source.path, 'cookies.sqlite'),
        ).writeAsString('fixture');
      }

      await createDatabase(profile);
      await access.save(AccessMode.firefox, profile.path);
      final queue = SqliteAuthorizedQueue(database);
      final batch = await queue.authorize(
        ids,
        false,
        const ConversionPreferences(),
      );
      await profile.rename(p.join(profiles.path, 'anterior'));
      await createDatabase(await Directory(profile.path).create());

      final session = ExecutionPipeline(
        repository,
        FixtureEngineSettings(),
        EngineManager(runner, FixtureEngineFiles()),
        runner,
        p.join(scratch.path, 'execution.lock'),
        queue: queue,
        access: access,
      );
      await expectLater(
        session.resume(
          batch.id,
          ProcessCancellation(),
          onProgress: (_) {},
          onChange: () {},
        ),
        throwsA(
          isA<ExecutionFailure>().having(
            (error) => error.issue,
            'motivo',
            ExecutionIssue.accessSourceChanged,
          ),
        ),
      );
      final paused = (await queue.pendingBatches()).single;
      expect(paused.pending, ids);
      expect(paused.issue, ExecutionIssue.accessSourceChanged);
      expect(runner.requests, isEmpty);
    },
    skip: !Platform.isWindows,
  );

  for (final tamper in [false, true]) {
    test(
      'P05 ${tamper ? 'recusa alteração do' : 'retoma'} parcial comprovado',
      () async {
        runner.verifiablePartial = true;
        final ids = await playlistJobs(1);
        final signal = BatchControl();
        final fake = _FixturePartial(signal.pause);
        final queue = SqliteAuthorizedQueue(database);
        final service = ExecutionPipeline(
          repository,
          FixtureEngineSettings(),
          EngineManager(runner, FixtureEngineFiles()),
          runner,
          p.join(scratch.path, 'execution.lock'),
          queue: queue,
          partialTransfer: fake,
        );
        final first = await service.run(
          ids,
          ProcessCancellation(),
          keepOriginal: false,
          control: signal,
          onProgress: (_) {},
          onChange: () {},
        );
        expect(first, isEmpty);
        final pending = (await service.pendingBatches()).single;
        expect(pending.pending, ids);
        expect(pending.issue, ExecutionIssue.paused);
        final db = MediaDatabase.open(File(database));
        final part = db.connection
            .select('SELECT path,stamp FROM partial_transfers')
            .single;
        db.close();
        expect(File(part['path'] as String).lengthSync(), 20);
        if (tamper) {
          await File(
            part['path'] as String,
          ).writeAsString('bytes alterados aqui');
        }
        final resumed = await service.resume(
          pending.id,
          ProcessCancellation(),
          control: BatchControl(),
          onProgress: (_) {},
          onChange: () {},
        );
        if (tamper) {
          expect(resumed.single.stage, isNot(ExecutionStage.done));
        } else {
          expect(fake.offsets, [0, 20]);
          expect(resumed.single.stage, ExecutionStage.done);
          expect(
            (await queue.overview(id: pending.id))!.groups.single.succeeded,
            1,
          );
        }
        expect(File(part['path'] as String).existsSync(), isTrue);
      },
      skip: !Platform.isWindows,
    );
  }

  test(
    'outra instância ocupada impede execução e conserva o novo lote',
    () async {
      final ids = await playlistJobs(2);
      final lease = File(
        p.join(scratch.path, 'execution.lock'),
      ).openSync(mode: FileMode.append);
      try {
        lease.lockSync(FileLock.exclusive, 0, 1);
        await expectLater(
          runQueue(ids),
          throwsA(
            isA<ExecutionFailure>().having(
              (error) => error.issue,
              'issue',
              ExecutionIssue.busy,
            ),
          ),
        );
        final queued = (await persistent.pendingBatches()).single;
        expect(queued.pending, ids);
        expect(queued.issue, ExecutionIssue.busy);
        expect(runner.requests, isEmpty);
      } finally {
        lease.closeSync();
      }
    },
  );

  test(
    'recupera pausa gravada entre o fechamento da tentativa e o avanço da fila',
    () async {
      final ids = await playlistJobs(3);
      final queue = SqliteAuthorizedQueue(database);
      final batch = await queue.authorize(
        ids,
        false,
        const ConversionPreferences(),
      );
      await queue.begin(batch.id);
      final paused = (await repository.claim(ids[0]))!;
      await queue.markInterruption(batch.id, ids[0], QueueInterruption.paused);
      await repository.finish(ids[0], paused.attempt, ExecutionIssue.cancelled);
      final cancelled = (await repository.claim(ids[1]))!;
      await queue.markInterruption(
        batch.id,
        ids[1],
        QueueInterruption.cancelled,
      );
      await queue.markInterruption(
        batch.id,
        ids[1],
        QueueInterruption.interrupted,
      );
      await repository.finish(
        ids[1],
        cancelled.attempt,
        ExecutionIssue.cancelled,
      );
      expect(await persistent.recover(), isTrue);
      expect((await queue.pendingBatches()).single.pending, [ids[2]]);
      expect((await repository.tasks()).first.stage, ExecutionStage.paused);
      expect((await SqliteWorkspaceRepository(database).remove()).protected, 2);
      expect(await queue.releaseItem(ids[0]), batch.id);
      expect((await queue.pendingBatches()).single.pending, [ids[0], ids[2]]);
      final overview = (await queue.overview(id: batch.id))!.groups.single;
      expect((overview.total, overview.succeeded), (3, 0));
      expect(overview.jobs, ids.toSet());
      final history = await queue.history(job: ids.first);
      expect(
        history.any(
          (entry) => entry.event == 'requested_paused' && entry.attempt == 1,
        ),
        isTrue,
      );
      expect(runner.requests, isEmpty);
    },
  );

  test(
    'P05 recupera cancelamento persistido antes da reivindicação de nova tentativa',
    () async {
      final ids = await playlistJobs(2);
      final queue = SqliteAuthorizedQueue(database);
      final batch = await queue.authorize(
        ids,
        false,
        const ConversionPreferences(),
      );
      final claimed = (await repository.claim(ids.first))!;
      await repository.finish(
        ids.first,
        claimed.attempt,
        ExecutionIssue.transient,
      );
      expect(await queue.reserveRetry(batch.id, ids.first), 1);
      await queue.markInterruption(
        batch.id,
        ids.first,
        QueueInterruption.cancelled,
      );
      expect(await persistent.recover(), isTrue);
      expect((await queue.pendingBatches()).single.pending, [ids.last]);
      expect(
        (await repository.tasks())
            .singleWhere((task) => task.id == ids.first)
            .stage,
        ExecutionStage.cancelled,
      );
      expect(runner.requests, isEmpty);
    },
  );

  test(
    'um Retry-After persistido protege outro lote e o vídeo fica aguardando',
    () async {
      final ids = await playlistJobs(2);
      final queue = SqliteAuthorizedQueue(database);
      final first = await queue.authorize(
        [ids[0]],
        false,
        const ConversionPreferences(),
      );
      final second = await queue.authorize(
        [ids[1]],
        false,
        const ConversionPreferences(),
      );
      final deadline = DateTime.now().add(const Duration(minutes: 4));
      await queue.blockUntil(first.id, deadline);
      expect(
        await SqliteAuthorizedQueue(database).providerBlockedUntil(),
        DateTime.fromMillisecondsSinceEpoch(deadline.millisecondsSinceEpoch),
      );
      await expectLater(
        queue.begin(second.id),
        throwsA(
          isA<ExecutionFailure>().having(
            (error) => error.issue,
            'issue',
            ExecutionIssue.providerLimit,
          ),
        ),
      );
      expect((await queue.pendingBatches()).expand((row) => row.pending), ids);
      expect(runner.requests, isEmpty);
    },
  );

  test(
    'sincroniza mídia publicada, libera o caminho e preserva histórico e intenções',
    () async {
      final id = await plan('aBcDeFg1234', 'Arquivo removido');
      expect((await run([id], keep: false)).single.stage, ExecutionStage.done);
      final target = File(p.join(destination.value, 'Arquivo removido.mp4'));
      await target.delete();
      final result = await SqliteMediaMaintenance(database).synchronize();
      expect(result.removed, 1);
      final libraryView = SqliteDownloadLibrary(database);
      expect(await libraryView.entries(), isEmpty);
      expect((await libraryView.entries(inactive: true)).single.jobId, id);
      final another = await plan('aBcDeFg1234', 'Arquivo removido');
      expect(another, isNot(id));
      expect(
        (await run([another], keep: false)).single.stage,
        ExecutionStage.done,
      );
      expect((await libraryView.entries()).single.jobId, another);
      expect(await target.exists(), isTrue);
    },
  );

  test(
    'biblioteca conserva o arquivo com leitura negada por ACL',
    () async {
      final id = await plan(videoId(1), 'Mídia sem permissão');
      expect((await run([id], keep: false)).single.stage, ExecutionStage.done);
      final saved = (await SqliteDownloadLibrary(database).entries()).single;
      final system = p.join(Platform.environment['SystemRoot']!, 'System32');
      final who = await Process.run(p.join(system, 'whoami.exe'), [
        '/user',
        '/fo',
        'csv',
        '/nh',
      ]);
      expect(who.exitCode, 0);
      final sid = RegExp(
        r'S-\d-(?:\d+-)+\d+',
      ).firstMatch(who.stdout as String)![0];
      final icacls = p.join(system, 'icacls.exe');
      final file = saved.file.path;
      try {
        final deny = await Process.run(icacls, [file, '/deny', '*$sid:(R)']);
        expect(deny.exitCode, 0);
        expect(
          inspectPublishedPresence(
            file,
            saved.file.physicalKey,
            (state) => state,
          ),
          LibraryFileState.permissionDenied,
        );
        final sync = await SqliteMediaMaintenance(database).synchronize();
        expect((sync.verified, sync.available, sync.removed), (1, 0, 0));
        expect(
          (await SqliteDownloadLibrary(database).entries()).single.id,
          saved.id,
        );
      } finally {
        final restore = await Process.run(icacls, [file, '/remove:d', '*$sid']);
        expect(restore.exitCode, 0);
      }
      expect(await File(file).exists(), isTrue);
    },
    skip: !Platform.isWindows,
  );

  for (final mode in ['recodificação', 'remux', 'MP3', 'Original separado']) {
    test('remove staging vazio após $mode', () async {
      runner.separate = mode == 'Original separado' || mode == 'MP3';
      runner.audioOnlyInput = mode == 'MP3';
      runner.inputVideoCodec = mode == 'recodificação' ? 'vp9' : 'h264';
      final profile = switch (mode) {
        'MP3' => OutputProfile.audio(128),
        'Original separado' => original,
        _ => const OutputProfile.video(VideoQuality.original),
      };
      final id = await plan(videoId(1), 'Mídia para limpeza', profile: profile);
      expect((await run([id], keep: false)).single.stage, ExecutionStage.done);
      expect(
        await Directory(
          destination.value,
        ).list().where((entry) => entry is Directory).isEmpty,
        isTrue,
      );
      final conversions = runner.requests.where(
        (request) =>
            request.executable.value.endsWith('ffmpeg.exe') &&
            p.basename(request.arguments.last).startsWith('midia.'),
      );
      expect(
        conversions.single.arguments,
        contains(switch (mode) {
          'recodificação' => 'libx264',
          'MP3' => 'libmp3lame',
          _ => 'copy',
        }),
      );
    });
  }

  test(
    'manutenção remove apenas staging antigo vazio com prova registrada',
    () async {
      final proven = await plan(videoId(1), 'Origem comprovada');
      final legacy = await plan(videoId(2), 'Origem legada');
      expect(
        await run([proven, legacy]),
        everyElement((stage: ExecutionStage.done, issue: null)),
      );
      final maintenance = SqliteMediaMaintenance(database);
      expect((await maintenance.cleanStaging()).preserved, 2);
      final tasks = await repository.tasks();
      final staged = [for (final task in tasks) Directory(task.stagingPath!)];
      for (final directory in staged) {
        expect(
          await File(p.join(directory.path, 'origem.input')).exists(),
          isTrue,
        );
        await for (final entry in directory.list()) {
          expect(entry, isA<File>());
          await entry.delete();
        }
      }
      final db = MediaDatabase.open(File(database));
      try {
        db.connection.execute(
          'DELETE FROM staging_identities WHERE attempt_id IN (SELECT id FROM job_attempts WHERE job_id=?)',
          [legacy],
        );
      } finally {
        db.close();
      }
      expect(await maintenance.cleanStaging(), (
        removed: 1,
        preserved: 0,
        unverified: 1,
        busy: false,
      ));
      expect(await staged[0].exists(), isFalse);
      expect(await staged[1].exists(), isTrue);
      expect((await maintenance.cleanStaging()).removed, 0);
    },
  );

  test(
    'Original e MP4 têm identidades distintas e disputam o mesmo caminho',
    () async {
      const id = 'aBcDeFg1234';
      await plan(id, 'Mesmo título');
      final data = await library.saveMetadata(
        CatalogResult([
          (
            position: 1,
            video: VideoMetadata(
              id: id,
              title: 'Mesmo título',
              native: NativeCatalog.fromYoutube(runner.formats),
            ),
          ),
        ]),
      );
      final request = PlanningRequest(
        catalog: data,
        destination: destination,
        global: OutputOptions(profile: original),
        selected: {1},
      );
      final preview = await planner.preview(request);
      expect(preview.single.state, PlanState.conflict);
      expect(
        p.windows.basename(preview.single.file!.value),
        'Mesmo título.mp4',
      );
      expect(original.identity, isNot(OutputOptions().identity));
      expect((await planner.confirm(request, preview)).blocked, 1);
    },
  );

  test('cancelamento no modo Original impede publicação', () async {
    final id = await plan('aBcDeFg1234', 'Cancela Original', profile: original);
    final stop = ProcessCancellation();
    final result = await run(
      [id],
      stop: stop,
      progress: (event) {
        if (event.stage == ExecutionStage.downloadingVideo) stop.cancel();
      },
    );
    expect(result.single.stage, ExecutionStage.cancelled);
    expect(
      await File(p.join(destination.value, 'Cancela Original.mp4')).exists(),
      isFalse,
    );
  });

  test(
    'publica o MP4 Original com o mesmo SHA-256 dos bytes baixados',
    () async {
      final id = await plan('aBcDeFg1234', 'Original único', profile: original);
      expect((await run([id], keep: false)).single.stage, ExecutionStage.done);
      final file = File(p.join(destination.value, 'Original único.mp4'));
      final expected = sha256
          .convert(utf8.encode('origem de teste'))
          .toString();
      expect(sha256.convert(await file.readAsBytes()).toString(), expected);
      final entry = (await SqliteDownloadLibrary(database).entries()).single;
      expect(entry.file.sha256, expected);
      expect(entry.mode, 'original');
      expect(entry.file.format, 'mp4');
      expect(entry.streamCopy, isFalse);
      expect(entry.videoCodec, 'h264');
      expect(entry.audioCodec, 'aac');
      expect(
        runner.requests.where(
          (request) => request.executable.value.endsWith('ffmpeg.exe'),
        ),
        isEmpty,
      );
    },
  );

  test(
    'reprocessa a unificação preservada sem baixar nem sondar encoders',
    () async {
      runner.separate = true;
      runner.conversionError = 'falha de unificação de teste';
      final id = await plan(
        'aBcDeFg1234',
        'Original separado',
        profile: original,
      );
      final result = await run([id], keep: false);
      expect(result.single.stage, ExecutionStage.failed);
      final failed = (await repository.tasks()).single;
      final attempt = failed.retryAttempt;
      expect(attempt, isNotNull);
      final video = File(p.join(failed.stagingPath!, 'origem.input'));
      final audio = File(p.join(failed.stagingPath!, 'faixa.input'));
      final bytes = [await video.readAsBytes(), await audio.readAsBytes()];
      final downloads = runner.requests
          .where((request) => request.arguments.contains('--format'))
          .length;
      runner.conversionError = null;
      final stages = <ExecutionStage>[];
      expect(
        (await run(
          [id],
          retryAttempt: attempt,
          progress: (event) => stages.add(event.stage),
        )).single.stage,
        ExecutionStage.done,
      );
      expect(stages, contains(ExecutionStage.merging));
      expect(stages, isNot(contains(ExecutionStage.converting)));
      expect(
        runner.requests.where(
          (request) => request.arguments.contains('--format'),
        ),
        hasLength(downloads),
      );
      final ffmpeg = runner.requests.where(
        (request) => request.executable.value.endsWith('ffmpeg.exe'),
      );
      expect(ffmpeg, hasLength(2));
      for (final request in ffmpeg) {
        for (final option in ['-c:v', '-c:a']) {
          expect(
            request.arguments[request.arguments.indexOf(option) + 1],
            'copy',
          );
        }
      }
      final entry = (await SqliteDownloadLibrary(database).entries()).single;
      expect(entry.streamCopy, isTrue);
      expect(entry.encoder, isNull);
      expect(gpuInventoryCalls, 0);
      expect(await video.readAsBytes(), bytes[0]);
      expect(await audio.readAsBytes(), bytes[1]);
    },
  );

  test('bloqueia se a extensão de origem mudar após a reserva', () async {
    final id = await plan(
      'aBcDeFg1234',
      'Mudança de extensão',
      profile: original,
    );
    runner.nativeExtension = 'mkv';
    expect((await run([id])).single.issue, ExecutionIssue.changed);
    expect(
      runner.requests.where(
        (request) => request.arguments.contains('--format'),
      ),
      isEmpty,
    );
    expect(
      await File(p.join(destination.value, 'Mudança de extensão.mp4')).exists(),
      isFalse,
    );
  });

  test(
    'aceita vídeo originalmente mudo e recusa áudio inesperadamente ausente',
    () async {
      runner.silent = true;
      final legitimate = await plan(
        'aBcDeFg1234',
        'Vídeo mudo',
        profile: original,
      );
      expect((await run([legitimate])).single.stage, ExecutionStage.done);
      runner.silent = false;
      final plannedAudio = await plan(
        'aBcDeFg1235',
        'Vídeo com som',
        profile: original,
      );
      runner.silent = true;
      expect((await run([plannedAudio])).single.issue, ExecutionIssue.changed);
      runner.silent = false;
      runner.missingProbedAudio = true;
      final missingAudio = await plan(
        'aBcDeFg1236',
        'Faixa ausente',
        profile: original,
      );
      expect(
        (await run([missingAudio])).single.issue,
        ExecutionIssue.validation,
      );
      expect(
        await File(p.join(destination.value, 'Faixa ausente.mp4')).exists(),
        isFalse,
      );
    },
  );

  test(
    'congela preferências no SQLite e registra fallback sem novo download',
    () async {
      final settings = SqliteInfrastructureSettings(database);
      await settings.saveConversion(
        const ConversionPreferences(
          encoder: VideoEncoder.nvenc,
          profile: PerformanceProfile.fast,
          preferRemux: false,
        ),
      );
      expect((await settings.loadConversion()).encoder, VideoEncoder.nvenc);
      expect((await settings.load()).paths, isEmpty);
      final id = await plan('aBcDeFg1234', 'Conversão com fallback');
      runner.hardwareListed = true;
      runner.hardwareFailure = '[h264_nvenc] Cannot load nvEncodeAPI64.dll';
      runner.emitProgress = true;
      Future<void>? changed;
      final events = <ExecutionProgress>[];
      final outcome = await run(
        [id],
        progress: (event) {
          events.add(event);
          if (event.stage == ExecutionStage.downloadingVideo) {
            changed ??= settings.saveConversion(
              const ConversionPreferences(
                encoder: VideoEncoder.cpu,
                profile: PerformanceProfile.quality,
              ),
            );
          }
        },
      );
      await changed;
      expect(outcome.single.stage, ExecutionStage.done);
      final source = runner.requests.where(
        (r) => r.arguments.contains('--format'),
      );
      expect(source, hasLength(1));
      expect(events.any((p) => p.conversion?.encoder == 'h264_nvenc'), isTrue);
      expect(
        events.any(
          (p) =>
              p.conversion?.encoder == 'libx264' && p.conversion?.fps == 90.1,
        ),
        isTrue,
      );
      final stored = MediaDatabase.open(File(database));
      try {
        final audit = stored.connection.select(
          'SELECT encoder,outcome FROM execution_encoders ORDER BY sequence',
        );
        expect(audit.map((r) => r['encoder']), [
          'h264_nvenc',
          'h264_nvenc',
          'libx264',
          'libx264',
        ]);
        expect(audit[1]['outcome'], contains('hardwareEncoding'));
        final json = stored.connection
            .select('SELECT conversion_preferences FROM execution_runs')
            .single['conversion_preferences'];
        expect(
          ConversionPreferences.decode(json).profile,
          PerformanceProfile.fast,
        );
        expect(
          (await repository.tasks()).single.warnings,
          contains(contains('CPU')),
        );
      } finally {
        stored.close();
      }
    },
    skip: !Platform.isWindows,
  );

  for (final (diagnostic, issue) in [
    (
      '[h264_nvenc] Error while opening encoder: No space left on device',
      ExecutionIssue.diskFull,
    ),
    (
      '[h264_nvenc] Error while opening encoder: Permission denied',
      ExecutionIssue.permission,
    ),
    (
      '[h264_nvenc] error while opening encoder: corrupt input',
      ExecutionIssue.conversion,
    ),
  ]) {
    test('não recorre à CPU diante de ${issue.name}', () async {
      await SqliteInfrastructureSettings(database).saveConversion(
        const ConversionPreferences(
          encoder: VideoEncoder.nvenc,
          preferRemux: false,
        ),
      );
      final id = await plan('aBcDeFg1234', 'Falha protegida');
      runner.hardwareListed = true;
      runner.hardwareFailure = diagnostic;
      expect((await run([id])).single.issue, issue);
      expect(
        runner.requests.where((r) => r.arguments.contains('libx264')),
        isEmpty,
      );
      final task = (await repository.tasks()).single;
      expect(task.publishedPath, isNull);
      expect(
        await File(p.join(task.stagingPath!, 'origem.input')).exists(),
        isTrue,
      );
    }, skip: !Platform.isWindows);
  }

  test('cancelamento de aceleração não aciona fallback', () async {
    await SqliteInfrastructureSettings(database).saveConversion(
      const ConversionPreferences(
        encoder: VideoEncoder.nvenc,
        preferRemux: false,
      ),
    );
    final id = await plan('aBcDeFg1234', 'Cancelar');
    runner.hardwareListed = true;
    final signal = ProcessCancellation();
    expect(
      (await run(
        [id],
        stop: signal,
        progress: (event) {
          if (event.conversion?.encoder == 'h264_nvenc') signal.cancel();
        },
      )).single.issue,
      ExecutionIssue.cancelled,
    );
    expect(
      runner.requests.where((r) => r.arguments.contains('libx264')),
      isEmpty,
    );
  }, skip: !Platform.isWindows);

  test(
    'reprocessa duas origens com nova tentativa e zero chamadas ao yt-dlp',
    () async {
      final id = await plan('aBcDeFg1234', 'Mesmas origens', subtitles: true);
      runner.separate = true;
      runner.emitProgress = true;
      runner.conversionError = 'falha controlada de conversão';
      final events = <ExecutionProgress>[];
      expect(
        (await run([id], progress: events.add)).single.issue,
        ExecutionIssue.conversion,
      );
      expect(
        events.where(
          (e) => e.stage == ExecutionStage.downloadingVideo && e.bytes == 16,
        ),
        hasLength(1),
      );
      expect(
        events.where(
          (e) => e.stage == ExecutionStage.downloadingAudio && e.bytes == 16,
        ),
        hasLength(1),
      );
      final failed = (await repository.tasks()).single;
      expect(failed.retryAttempt, isNotNull);
      final originalStage = failed.stagingPath!;
      expect(
        await File(p.join(originalStage, 'origem.input')).readAsString(),
        'origem de teste',
      );
      expect(
        await File(p.join(originalStage, 'faixa.input')).readAsString(),
        'faixa de teste',
      );
      expect((await run([id])).single.issue, ExecutionIssue.unavailableTask);
      runner.requests.clear();
      runner.conversionError = null;
      events.clear();
      expect(
        (await run(
          [id],
          keep: false,
          retryAttempt: failed.retryAttempt,
          progress: events.add,
        )).single.stage,
        ExecutionStage.done,
      );
      expect(
        events.where(
          (e) => e.stage == ExecutionStage.converting && e.fraction != null,
        ),
        isNotEmpty,
      );
      expect(
        events.where(
          (e) =>
              e.stage == ExecutionStage.downloadingVideo ||
              e.stage == ExecutionStage.downloadingAudio,
        ),
        isEmpty,
      );
      expect(
        runner.requests.where(
          (r) => p.basename(r.executable.value) == 'yt-dlp.exe',
        ),
        isEmpty,
      );
      expect(
        await File(p.join(originalStage, 'origem.input')).readAsString(),
        'origem de teste',
      );
      expect(
        await File(p.join(originalStage, 'faixa.input')).readAsString(),
        'faixa de teste',
      );
      final current = (await repository.tasks()).single;
      expect(current.retryAttempt, isNull);
      expect(current.subtitlesPending, isTrue);
      expect(current.stagingPath, isNot(originalStage));
      expect(await Directory(current.stagingPath!).exists(), isFalse);
      final db = MediaDatabase.open(File(database));
      addTearDown(db.close);
      final attempts = db.connection.select(
        'SELECT status FROM job_attempts ORDER BY id',
      );
      expect(attempts.map((r) => r['status']), ['failed', 'succeeded']);
      final lineage = db.connection
          .select('SELECT * FROM execution_retries')
          .single;
      expect(lineage['previous_attempt_id'], failed.retryAttempt);
      expect(lineage['source_attempt_id'], failed.retryAttempt);
    },
    skip: !Platform.isWindows,
  );

  test('download parcial não oferece reprocessamento', () async {
    final id = await plan('aBcDeFg1234', 'Faixa incompleta');
    runner.partial = true;
    expect((await run([id])).single.issue, ExecutionIssue.interrupted);
    final task = (await repository.tasks()).single;
    expect(
      await File(p.join(task.stagingPath!, 'origem.input.part')).exists(),
      isTrue,
    );
    expect(task.retryAttempt, isNull);
    final db = MediaDatabase.open(File(database));
    addTearDown(db.close);
    expect(db.connection.select('SELECT * FROM execution_sources'), isEmpty);
  }, skip: !Platform.isWindows);

  test(
    'planejamento atualiza a duplicidade após registro e publicação',
    () async {
      const video = VideoMetadata(
        id: 'aBcDeFg1234',
        title: 'Duplicidade',
        availability: Availability.available,
      );
      final catalog = await library.saveMetadata(
        CatalogResult([(position: 1, video: video)]),
      );
      final request = PlanningRequest(
        catalog: catalog,
        destination: destination,
        global: OutputOptions(),
        selected: {1},
      );
      final before = await planner.preview(request);
      expect(before.single.state, PlanState.fresh);
      expect((await planner.confirm(request, before)).added, 1);
      expect((await planner.preview(request)).single.state, PlanState.queued);
      final id = (await repository.tasks()).single.id;
      expect((await run([id])).single.stage, ExecutionStage.done);
      expect((await planner.preview(request)).single.state, PlanState.valid);
    },
    skip: !Platform.isWindows,
  );

  test(
    'origem preservada alterada exige novo plano, sem download',
    () async {
      final id = await plan('aBcDeFg1234', 'Origem alterada');
      runner.conversionError = 'falha controlada de conversão';
      expect((await run([id])).single.issue, ExecutionIssue.conversion);
      final failed = (await repository.tasks()).single;
      final source = File(p.join(failed.stagingPath!, 'origem.input'));
      await source.writeAsString('x' * (await source.length()));
      runner.requests.clear();
      final result = (await run([
        id,
      ], retryAttempt: failed.retryAttempt)).single;
      expect(result.issue, ExecutionIssue.preservedSource);
      final current = (await repository.tasks()).single;
      expect(current.retryAttempt, isNull);
      expect(await source.exists(), isTrue);
      expect(current.publishedPath, isNull);
      expect(runner.requests, isEmpty);
    },
    skip: !Platform.isWindows,
  );

  test(
    'sequência explícita registra dois artefatos e mantém as preferências de legenda',
    () async {
      final first = await plan(
        'aBcDeFg1234',
        'Canção preexistente',
        subtitles: true,
      );
      final second = await plan('aBcDeFg1235', 'Título B');
      expect(runner.requests, isEmpty);
      expect(
        (await repository.tasks()).every(
          (item) => item.stage == ExecutionStage.waiting,
        ),
        isTrue,
      );
      final phases = <(int, ExecutionStage)>[];
      final result = await run(
        [first, second],
        keep: false,
        progress: (event) => phases.add((event.jobId, event.stage)),
      );
      expect(result.map((e) => e.stage), [
        ExecutionStage.done,
        ExecutionStage.done,
      ]);
      expect(
        phases.indexOf((first, ExecutionStage.done)),
        lessThan(phases.indexOf((second, ExecutionStage.querying))),
      );
      final all = await SqliteExecutionRepository(database).tasks();
      expect(all.map((item) => item.height), [360, 360]);
      expect(all.first.subtitlesPending, isTrue);
      expect(all.first.warnings, contains(contains('P05')));
      expect(
        await File(all.first.publishedPath!).readAsString(),
        'mídia convertida',
      );
      expect(await Directory(all.first.stagingPath!).exists(), isFalse);
      final db = MediaDatabase.open(File(database));
      addTearDown(db.close);
      expect(
        db.connection
            .select('SELECT count(*) AS n FROM artifact_attestations')
            .single['n'],
        2,
      );
      expect(
        db.connection
            .select('SELECT count(*) AS n FROM artifact_path_owners')
            .single['n'],
        2,
      );
      expect(
        runner.requests
            .where((request) => request.arguments.contains('--format'))
            .length,
        2,
      );
      expect(
        runner.requests.any(
          (request) => request.arguments.contains('artist=Cláudia'),
        ),
        isTrue,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'aquisição concorrente do mesmo ID permite somente uma tentativa',
    () async {
      final id = await plan('aBcDeFg1234', 'Concorrente');
      final results = await Future.wait([
        repository.claim(id),
        SqliteExecutionRepository(database).claim(id),
      ]);
      expect(results.nonNulls, hasLength(1));
      expect(await repository.claim(id), isNull);
      expect(runner.requests, isEmpty);
      final db = MediaDatabase.open(File(database));
      addTearDown(db.close);
      expect(
        db.connection
            .select('SELECT count(*) AS n FROM execution_runs')
            .single['n'],
        1,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'HTTP 429 durante transferência preserva o parcial e inicia o próximo vídeo',
    () async {
      final first = await plan('aBcDeFg1234', 'Original');
      final next = await plan('aBcDeFg1235', 'Aguardando');
      runner.throttledDownloads.add('aBcDeFg1234');
      final result = await run([first, next]);
      expect(result.first.issue, ExecutionIssue.rateLimit);
      expect(result.last.stage, ExecutionStage.done);
      final requests = runner.requests.where(
        (request) => request.arguments.contains('--format'),
      );
      expect(
        requests.map(
          (request) => Uri.parse(request.arguments.last).queryParameters['v'],
        ),
        ['aBcDeFg1234', 'aBcDeFg1235'],
      );
      expect(
        await Directory(
          destination.value,
        ).list(recursive: true).any((entry) => entry.path.endsWith('.part')),
        isTrue,
      );
    },
    skip: !Platform.isWindows,
  );

  for (final (message, issue) in [
    ('No space left on device', ExecutionIssue.diskFull),
    ('Permission denied', ExecutionIssue.permission),
    ('Video encoder returned a failure', ExecutionIssue.conversion),
  ]) {
    test(
      'erro $issue preserva origem e impede a publicação',
      () async {
        final id = await plan('aBcDeFg1234', 'Original');
        runner.conversionError = message;
        final result = await run([id], keep: false);
        expect(result.single.issue, issue);
        final row = (await repository.tasks()).single;
        expect(row.publishedPath, isNull);
        expect(
          await File(p.join(row.stagingPath!, 'origem.input')).exists(),
          isTrue,
        );
        expect(await File(row.plannedPath!).exists(), isFalse);
      },
      skip: !Platform.isWindows,
    );
  }

  test(
    'cancelamento antes de validar conserva a origem e não publica',
    () async {
      final id = await plan('aBcDeFg1234', 'Interrompido');
      final signal = ProcessCancellation();
      final result = await run(
        [id],
        stop: signal,
        progress: (event) {
          if (event.stage == ExecutionStage.converting) signal.cancel();
        },
      );
      expect(result.single.issue, ExecutionIssue.cancelled);
      final item = (await repository.tasks()).single;
      expect(
        await File(p.join(item.stagingPath!, 'origem.input')).exists(),
        isTrue,
      );
      expect(item.publishedPath, isNull);
    },
    skip: !Platform.isWindows,
  );

  test('retém tarefas P03-R1 ao aplicar a migração 4', () async {
    final db = MediaDatabase.open(
      File(database),
      migrations: mediaMigrations.take(3).toList(),
    );
    db.connection.execute(
      "INSERT INTO videos VALUES ('aBcDeFg1234','Título',NULL,NULL)",
    );
    db.connection.execute(
      '''
      INSERT INTO jobs(youtube_id,output_profile,output_format,quality,destination,destination_key,status,created_at,updated_at)
      VALUES (?,?,?,?,?,?,'queued',1,1)
      ''',
      [
        'aBcDeFg1234',
        '["mp4","original"]',
        'mp4',
        'original',
        destination.value,
        destination.identity,
      ],
    );
    db.close();
    final results = await repository.tasks();
    expect(results.single.id, 1);
    expect(results.single.runnable, isFalse);
    expect(await repository.claim(1), isNull);
    final current = MediaDatabase.open(File(database));
    addTearDown(current.close);
    expect(current.versions.schemaVersion, mediaMigrations.last.version);
    expect(
      current.connection.select('SELECT status FROM jobs').single['status'],
      'queued',
    );
  }, skip: !Platform.isWindows);

  test(
    'migração 5 mantém o banco v4 preenchido e não inventa comprovantes',
    () async {
      final v4 = MediaDatabase.open(
        File(database),
        migrations: mediaMigrations.take(4).toList(),
      );
      final sql = v4.connection;
      final jobs = SqliteJobRepository(v4);
      const profile = OutputProfile.video(VideoQuality.original);
      final target = WindowsPath.parse(
        p.join(destination.value, 'Arquivo.mp4'),
      );
      final key = target.identity;
      sql.execute(
        "INSERT INTO videos(youtube_id,title) VALUES ('aBcDeFg1234','Arquivo'),('aBcDeFg1235','Arquivo')",
      );
      final success = jobs.enqueue(
        videoId: 'aBcDeFg1234',
        profile: profile,
        destination: destination,
      );
      final old = jobs.startAttempt(success);
      jobs.recordSuccess(success, old, (
        path: target,
        bytes: 6,
        height: 360,
        bitrate: null,
      ));
      final artifact = sql.select('SELECT id FROM artifacts').single['id'];
      final digest = 'a' * 64;
      final physical = 'file-id:${'a' * 48}';
      sql.execute('INSERT INTO artifact_attestations VALUES (?,?,?,?,?,?,?)', [
        artifact,
        physical,
        digest,
        4000,
        'h264',
        'aac',
        1,
      ]);
      sql.execute('INSERT INTO artifact_path_owners VALUES (?,?)', [
        key,
        artifact,
      ]);
      sql.execute(
        'INSERT INTO execution_runs(attempt_id,stage,intent,updated_at) VALUES (?,?,?,?)',
        [
          old,
          'done',
          jsonEncode({'target': target.value}),
          10,
        ],
      );
      final failed = jobs.enqueue(
        videoId: 'aBcDeFg1235',
        profile: profile,
        destination: destination,
      );
      sql.execute('INSERT INTO planned_jobs VALUES (?,?,?,?,?,?,?,?)', [
        failed,
        key,
        physical,
        destination.identity,
        jsonEncode({
          ...OutputOptions(profile: profile, subtitles: true).toJson(),
          'file': target.value,
          'replacementObservation': {
            'physicalKey': physical,
            'sha256': digest,
            'bytes': 6,
            'modifiedMicros': 100,
          },
        }),
        'replace',
        null,
        'Arquivo',
      ]);
      final interrupted = jobs.startAttempt(failed);
      jobs.failAttempt(failed, interrupted, AttemptFailure.failed);
      sql.execute(
        'INSERT INTO execution_runs(attempt_id,stage,staging,issue,updated_at) VALUES (?,?,?,?,?)',
        [
          interrupted,
          'failed',
          p.join(destination.value, '.mediaflow-v4'),
          'conversion',
          20,
        ],
      );
      final tables = [
        'jobs',
        'job_attempts',
        'planned_jobs',
        'artifacts',
        'artifact_attestations',
        'artifact_path_owners',
        'artifact_supersessions',
        'execution_runs',
      ];
      final before = {
        for (final table in tables)
          table: sql.select('SELECT * FROM $table').map(Map.of).toList(),
      };
      final ledger = sql
          .select('SELECT * FROM schema_migrations ORDER BY version')
          .map(Map.of)
          .toList();
      v4.close();

      final opened = MediaDatabase.open(File(database));
      addTearDown(opened.close);
      expect(opened.versions.schemaVersion, mediaMigrations.last.version);
      expect(
        opened.connection.select(
          'SELECT * FROM schema_migrations WHERE version <= 4 ORDER BY version',
        ),
        ledger,
      );
      for (final table in tables) {
        final rows = opened.connection.select('SELECT * FROM $table');
        final original = before[table]!;
        if (table == 'execution_runs') {
          expect(
            rows.every((row) => row['conversion_preferences'] == null),
            isTrue,
          );
          expect(
            rows.map((row) => Map.of(row)..remove('conversion_preferences')),
            original,
          );
        } else if (table == 'planned_jobs') {
          expect(
            rows.every((row) => row['authorized_conversion'] == null),
            isTrue,
          );
          expect(
            rows.map((row) => Map.of(row)..remove('authorized_conversion')),
            original,
          );
        } else {
          expect(rows, original, reason: table);
        }
      }
      expect(
        opened.connection.select('SELECT * FROM execution_sources'),
        isEmpty,
      );
      expect(
        opened.connection.select('SELECT * FROM execution_retries'),
        isEmpty,
      );
      final tasks = await repository.tasks();
      expect(tasks.last.retryAttempt, isNull);
      expect(tasks.last.subtitlesPending, isTrue);
      expect(tasks.last.warnings, contains(contains('Revise o planejamento.')));
    },
    skip: !Platform.isWindows,
  );

  test(
    'substituição troca a propriedade e preserva tentativas e arquivo anterior',
    () async {
      final first = await plan('aBcDeFg1234', 'Mesmo título');
      expect((await run([first])).single.stage, ExecutionStage.done);
      final second = await plan('aBcDeFg1235', 'Mesmo título', replace: true);
      expect(
        (await run([second], keep: false)).single.stage,
        ExecutionStage.done,
      );
      final tasks = await repository.tasks();
      expect(tasks.map((row) => row.stage), [
        ExecutionStage.done,
        ExecutionStage.done,
      ]);
      expect(tasks.first.publishedPath, isNull);
      expect(
        tasks.first.warnings,
        contains('O arquivo foi substituído por outra tarefa.'),
      );
      expect(tasks.last.publishedPath, isNotNull);
      expect(
        await File(
          p.join(tasks.last.stagingPath!, 'anterior.backup'),
        ).readAsString(),
        'mídia convertida',
      );
      final db = MediaDatabase.open(File(database));
      addTearDown(db.close);
      final saved = db.connection.select(
        'SELECT id, job_id FROM artifacts ORDER BY id',
      );
      expect(saved.map((row) => row['job_id']), [first, second]);
      expect(
        db.connection
            .select(
              'SELECT artifact_id, replacement_id FROM artifact_supersessions',
            )
            .single,
        {'artifact_id': saved.first['id'], 'replacement_id': saved.last['id']},
      );
      expect(
        db.connection
            .select('SELECT artifact_id FROM artifact_path_owners')
            .single['artifact_id'],
        saved.last['id'],
      );
      expect(db.connection.select('SELECT id FROM job_attempts'), hasLength(2));
    },
    skip: !Platform.isWindows,
  );

  test(
    'reaproveitamento concluído remove staging e mantém a mídia de origem',
    () async {
      final first = await plan(videoId(1), 'Origem de reaproveitamento');
      expect(
        (await run([first], keep: false)).single.stage,
        ExecutionStage.done,
      );
      final source = File((await repository.tasks()).single.publishedPath!);
      final original = await source.readAsBytes();
      final folder = await Directory(p.join(scratch.path, 'reuso')).create();
      final reuse = await plan(
        videoId(1),
        'Origem de reaproveitamento',
        folder: WindowsPath.parse(folder.path),
        reuse: true,
      );
      runner.requests.clear();
      expect(
        (await run([reuse], keep: false)).single.stage,
        ExecutionStage.done,
      );
      final target = (await repository.tasks()).last;
      expect(await File(target.publishedPath!).readAsBytes(), original);
      expect(await source.readAsBytes(), original);
      expect(await Directory(target.stagingPath!).exists(), isFalse);
      expect(
        runner.requests.every(
          (request) => request.executable.value.endsWith('ffprobe.exe'),
        ),
        isTrue,
      );
    },
  );

  test('reaproveitamento alterado não recorre ao yt-dlp', () async {
    final first = await plan('aBcDeFg1234', 'Origem registrada');
    expect((await run([first])).single.stage, ExecutionStage.done);
    final original = (await repository.tasks()).single.publishedPath!;
    final reuseFolder = await Directory(p.join(scratch.path, 'reuso')).create();
    final reuse = await plan(
      'aBcDeFg1234',
      'Origem registrada',
      folder: WindowsPath.parse(reuseFolder.path),
      reuse: true,
    );
    await File(original).writeAsString('arquivo alterado', flush: true);
    runner.requests.clear();
    final result = (await run([reuse])).single;
    expect(result.issue, ExecutionIssue.reuse);
    expect(runner.requests, isEmpty);
    expect(await File(original).readAsString(), 'arquivo alterado');
    final task = (await repository.tasks()).last;
    expect(task.publishedPath, isNull);
    expect(await File(task.plannedPath!).exists(), isFalse);
  }, skip: !Platform.isWindows);

  for (final afterPublication in [false, true]) {
    test(
      'consistência SQLite diante de falha ${afterPublication ? 'na confirmação' : 'na intenção'}',
      () async {
        final id = await plan('aBcDeFg1234', 'Arquivo íntegro');
        final db = MediaDatabase.open(File(database));
        if (afterPublication) {
          db.connection.execute('''
          CREATE TRIGGER test_failure BEFORE INSERT ON artifact_attestations
          BEGIN SELECT RAISE(ABORT, 'falha de confirmação'); END
        ''');
        } else {
          db.connection.execute('''
          CREATE TRIGGER test_failure BEFORE UPDATE OF intent ON execution_runs
          BEGIN SELECT RAISE(ABORT, 'falha de intenção'); END
        ''');
        }
        db.close();
        final result = (await run([id], keep: false)).single;
        expect(result.issue, ExecutionIssue.database);
        final row = (await SqliteExecutionRepository(database).tasks()).single;
        expect(row.publishedPath, isNull);
        expect(row.runnable, isFalse);
        expect(await File(row.plannedPath!).exists(), afterPublication);
        expect(
          await File(p.join(row.stagingPath!, 'origem.input')).exists(),
          isTrue,
        );
        expect(await repository.claim(id), isNull);
        final reopened = MediaDatabase.open(File(database));
        addTearDown(reopened.close);
        expect(reopened.connection.select('SELECT id FROM artifacts'), isEmpty);
        expect(
          reopened.connection
              .select('SELECT intent FROM execution_runs')
              .single['intent'],
          afterPublication ? isNotNull : isNull,
        );
      },
      skip: !Platform.isWindows,
    );
  }

  test(
    'bloqueia a disputa de duas tarefas pelo mesmo caminho físico',
    () async {
      final one = await plan('aBcDeFg1234', 'Primeiro');
      final two = await plan('aBcDeFg1235', 'Segundo');
      final db = MediaDatabase.open(File(database));
      final first = db.connection.select(
        'SELECT file_key FROM planned_jobs WHERE job_id=?',
        [one],
      ).single['file_key'];
      db.connection.execute(
        'UPDATE planned_jobs SET file_key=? WHERE job_id=?',
        [first, two],
      );
      db.close();
      final output = await run([one]);
      expect(output.single.issue, ExecutionIssue.conflict);
      expect(runner.requests, isEmpty);
    },
    skip: !Platform.isWindows,
  );
}
