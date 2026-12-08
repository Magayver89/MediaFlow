import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

final class _Settings implements InfrastructureSettingsRepository {
  @override
  Future<InfrastructureSettings> load() async => InfrastructureSettings({
    InfrastructurePath.engineDirectory: WindowsPath.parse(r'C:\Fixture'),
  });

  @override
  Future<void> setPath(InfrastructurePath key, WindowsPath? value) =>
      throw UnimplementedError();
}

final class _Files implements EngineFiles {
  @override
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  }) async => (state: EngineState.available, executable: path);
}

final class _Runner implements ProcessRunner {
  final requests = <ProcessRequest>[];
  String? conversionError;
  bool limit = false;
  bool badProbe = false;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    requests.add(request);
    if (cancellation?.isCancelled == true) {
      return const ProcessReport(ProcessOutcome.cancelled);
    }
    final tool = p.basename(request.executable.value);
    final args = request.arguments;
    ProcessReport output(String data) {
      onOutput?.call((channel: OutputChannel.stdout, text: data));
      return ProcessReport(ProcessOutcome.exited, exitCode: 0, stdout: data);
    }

    if (tool == 'yt-dlp.exe' && args.contains('--dump-single-json')) {
      if (limit) {
        return const ProcessReport(
          ProcessOutcome.exited,
          exitCode: 1,
          stderr: 'ERROR: HTTP Error 429',
        );
      }
      return output(
        jsonEncode({
          'id': Uri.parse(args.last).queryParameters['v'],
          'duration': 4,
          'formats': [
            {
              'format_id': '18',
              'height': 360,
              'vcodec': 'avc1.42001E',
              'acodec': 'mp4a.40.2',
              'filesize': 5000,
            },
          ],
          'artist': 'Cláudia',
          'album': 'Edição São Paulo',
          'release_year': 2025,
        }),
      );
    }
    if (tool == 'yt-dlp.exe') {
      final file = File(args[args.indexOf('-o') + 1]);
      await file.writeAsString('origem de teste', flush: true);
      onOutput?.call((
        channel: OutputChannel.stdout,
        text: 'MF_DOWNLOAD 16|32|NA|4000|1\n',
      ));
      if (cancellation?.isCancelled == true) {
        return const ProcessReport(ProcessOutcome.cancelled);
      }
      return output('');
    }
    if (tool == 'ffmpeg.exe') {
      if (conversionError != null) {
        return ProcessReport(
          ProcessOutcome.exited,
          exitCode: 1,
          stderr: conversionError!,
        );
      }
      await File(args.last).writeAsString('mídia convertida', flush: true);
      return output('out_time_us=2000000\nprogress=continue\n');
    }
    if (badProbe && args.last.endsWith('midia.mp4')) return output('{}');
    return output(
      jsonEncode({
        'format': {
          'format_name': 'mov,mp4',
          'tags': {'major_brand': 'isom'},
          'size': await File(args.last).length(),
          'duration': '4.0',
        },
        'streams': [
          {
            'index': 0,
            'codec_type': 'video',
            'codec_name': 'h264',
            'width': 640,
            'height': 360,
            'pix_fmt': 'yuv420p',
            'disposition': {'attached_pic': 0},
          },
          {
            'index': 1,
            'codec_type': 'audio',
            'codec_name': 'aac',
            'bit_rate': '128000',
          },
        ],
      }),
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
  late _Runner runner;
  late DownloadPlanner planner;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('mediaflow-pipeline-test-');
    addTearDown(() => scratch.delete(recursive: true));
    final folder = await Directory(p.join(scratch.path, 'destino')).create();
    destination = WindowsPath.parse(folder.path);
    database = p.join(scratch.path, 'mediaflow.db');
    library = SqliteCatalogRepository(database);
    repository = SqliteExecutionRepository(database);
    runner = _Runner();
    final settings = _Settings();
    final engines = EngineManager(runner, _Files());
    pipeline = ExecutionPipeline(
      repository,
      settings,
      engines,
      runner,
      p.join(scratch.path, 'execution.lock'),
    );
    planner = DownloadPlanner(
      library,
      const WindowsPlanningPaths(),
      LocalMediaValidation(settings, engines, runner),
    );
  });

  Future<int> plan(
    String id,
    String title, {
    bool subtitles = false,
    bool replace = false,
    WindowsPath? folder,
    bool reuse = false,
  }) async {
    final data = await library.saveMetadata(
      CatalogResult([
        (
          position: 1,
          video: VideoMetadata(
            id: id,
            title: title,
            availability: Availability.available,
          ),
        ),
      ]),
    );
    final request = PlanningRequest(
      catalog: data,
      destination: folder ?? destination,
      global: OutputOptions(subtitles: subtitles),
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
  }) => pipeline.run(
    ids,
    stop ?? ProcessCancellation(),
    keepOriginal: keep,
    onProgress: progress ?? (_) {},
    onChange: () {},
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
      expect(await Directory(all.first.stagingPath!).list().isEmpty, isTrue);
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
    'HTTP 429 interrompe a seleção e deixa a tarefa seguinte sem tentativa',
    () async {
      final first = await plan('aBcDeFg1234', 'Original');
      final next = await plan('aBcDeFg1235', 'Aguardando');
      runner.limit = true;
      final result = await run([first, next]);
      expect(result.single.issue, ExecutionIssue.rateLimit);
      expect(runner.requests, hasLength(1));
      expect((await repository.tasks()).last.stage, ExecutionStage.waiting);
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
    expect(current.versions.schemaVersion, 4);
    expect(
      current.connection.select('SELECT status FROM jobs').single['status'],
      'queued',
    );
  }, skip: !Platform.isWindows);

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
