@Tags(['windows-publication'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_authorized_queue.dart';
import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

import '../support/execution_fakes.dart';

const _previousBytes = 'mídia anterior Windows';
const _newBytes = 'mídia nova Windows';
const _contender = 'mídia de outro processo';
const _origin = 'origem de teste';

String _sha(String value) => sha256.convert(utf8.encode(value)).toString();
Future<String> _fileSha(String path) async =>
    (await sha256.bind(File(path).openRead()).single).toString();

void main() {
  final workerPath = Platform.environment['MEDIAFLOW_P04_PUBLICATION_FIXTURE'];
  final skip = !Platform.isWindows || workerPath == null;
  late Directory scratch;
  late String database;
  late String destination;
  late String target;
  late SqliteExecutionRepository repo;
  late int first;
  late int pending;

  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('mediaflow-p04r1-crash-');
    addTearDown(() => scratch.delete(recursive: true));
    destination = (await Directory(
      p.join(scratch.path, 'destino'),
    ).create()).path;
    database = p.join(scratch.path, 'mediaflow.db');
    target = p.join(destination, 'Título em teste.mp4');
    repo = SqliteExecutionRepository(database);
    final library = SqliteCatalogRepository(database);
    final runner = FixtureMediaRunner()..convertedContent = _previousBytes;
    final settings = FixtureEngineSettings();
    final engines = EngineManager(runner, FixtureEngineFiles());
    final planner = DownloadPlanner(
      library,
      const WindowsPlanningPaths(),
      LocalMediaValidation(settings, engines, runner),
    );

    Future<int> plan(String id, {bool replace = false}) async {
      final catalog = await library.saveMetadata(
        CatalogResult([
          (
            position: 1,
            video: VideoMetadata(
              id: id,
              title: 'Título em teste',
              availability: Availability.available,
            ),
          ),
        ]),
      );
      final request = PlanningRequest(
        catalog: catalog,
        destination: WindowsPath.parse(destination),
        global: OutputOptions(),
        selected: {1},
        decisions: replace
            ? {1: (choice: ConflictChoice.replace, name: null)}
            : {},
      );
      expect(
        (await planner.confirm(request, await planner.preview(request))).added,
        1,
      );
      return (await repo.tasks()).last.id;
    }

    first = await plan('aBcDeFg1234');
    final pipeline = ExecutionPipeline(
      repo,
      settings,
      engines,
      runner,
      p.join(scratch.path, 'execution.lock'),
    );
    expect(
      (await pipeline.run(
        [first],
        ProcessCancellation(),
        keepOriginal: true,
        onProgress: (_) {},
        onChange: () {},
      )).single.stage,
      ExecutionStage.done,
    );
    expect(await _fileSha(target), _sha(_previousBytes));
    pending = await plan('aBcDeFg1235', replace: true);
  });

  Future<
    ({
      String staging,
      int attempt,
      String job,
      String status,
      String stage,
      String? issue,
      Map<String, dynamic>? intent,
      int owner,
      String ownerSha,
      int sourceProofs,
    })
  >
  snapshot() async {
    final connection = MediaDatabase.open(File(database));
    try {
      final db = connection.connection;
      final record = db
          .select(
            '''
        SELECT j.status AS job, a.status, a.id, r.staging, r.stage, r.issue, r.intent
        FROM jobs j JOIN job_attempts a ON a.job_id=j.id
        JOIN execution_runs r ON r.attempt_id=a.id WHERE j.id=?
      ''',
            [pending],
          )
          .single;
      final ownership = db.select('''
        SELECT a.job_id,t.sha256 FROM artifact_path_owners o
        JOIN artifacts a ON a.id=o.artifact_id
        JOIN artifact_attestations t ON t.artifact_id=a.id
      ''').single;
      return (
        staging: record['staging'] as String,
        attempt: record['id'] as int,
        job: record['job'] as String,
        status: record['status'] as String,
        stage: record['stage'] as String,
        issue: record['issue'] as String?,
        intent: record['intent'] == null
            ? null
            : jsonDecode(record['intent'] as String) as Map<String, dynamic>,
        owner: ownership['job_id'] as int,
        ownerSha: ownership['sha256'] as String,
        sourceProofs: db
            .select('SELECT attempt_id FROM execution_sources')
            .length,
      );
    } finally {
      connection.close();
    }
  }

  Future<void> noReplay(int attempt) async {
    final reloaded = SqliteExecutionRepository(database);
    expect((await reloaded.tasks()).last.retryAttempt, isNull);
    expect(await reloaded.claim(pending), isNull);
    expect(await reloaded.claim(pending, retryAttempt: attempt), isNull);
  }

  for (final (id, point) in [
    ('A', PublicationCheckpoint.intentPersisted),
    ('B', PublicationCheckpoint.previousMoved),
    ('C', PublicationCheckpoint.filePublished),
    ('D', PublicationCheckpoint.databaseCommitted),
  ]) {
    test('$id encerra abruptamente o proprietário em ${point.name}', () async {
      final worker = await _Worker.start(database, pending, point.name);
      addTearDown(worker.close);
      final saw = await worker.next();
      expect(saw['barrier'], point.name);
      await worker.terminate(saw['pid'] as int);
      final state = await snapshot();
      final afterCommit = point == PublicationCheckpoint.databaseCommitted;
      final afterPublish =
          afterCommit || point == PublicationCheckpoint.filePublished;
      final intent = state.intent!;
      expect(intent['target'], target);
      expect(intent['staged']['sha256'], _sha(_newBytes));
      expect(intent['previous']['sha256'], _sha(_previousBytes));
      expect(state.owner, afterCommit ? pending : first);
      expect(state.ownerSha, _sha(afterCommit ? _newBytes : _previousBytes));
      expect(state.job, afterCommit ? 'succeeded' : 'validating');
      expect(state.status, afterCommit ? 'succeeded' : 'downloading');
      expect(state.stage, afterCommit ? 'done' : 'publishing');
      expect(state.sourceProofs, 2);
      final backup = intent['backup'] as String;
      final staged = intent['stagedFile'] as String;
      expect(
        await _fileSha(p.join(state.staging, 'origem.input')),
        _sha(_origin),
      );
      if (point == PublicationCheckpoint.intentPersisted) {
        expect(await _fileSha(target), _sha(_previousBytes));
        expect(await File(backup).exists(), isFalse);
      } else {
        expect(await _fileSha(backup), _sha(_previousBytes));
      }
      if (point == PublicationCheckpoint.previousMoved) {
        expect(await File(target).exists(), isFalse);
      }
      if (afterPublish) {
        expect(await _fileSha(target), _sha(_newBytes));
        expect(await File(staged).exists(), isFalse);
      } else {
        expect(await _fileSha(staged), _sha(_newBytes));
      }
      await noReplay(state.attempt);
    }, skip: skip);
  }

  for (final point in PublicationCheckpoint.values) {
    test(
      'P05 reconcilia ${point.name} após encerramento e exige ação para despachar',
      () async {
        final queue = SqliteAuthorizedQueue(database);
        final batch = await queue.authorize(
          [pending],
          false,
          const ConversionPreferences(),
        );
        await queue.begin(batch.id);
        final worker = await _Worker.start(database, pending, point.name);
        addTearDown(worker.close);
        final checkpoint = await worker.next();
        expect(checkpoint['barrier'], point.name);
        final runner = FixtureMediaRunner();
        final service = ExecutionPipeline(
          repo,
          FixtureEngineSettings(),
          EngineManager(runner, FixtureEngineFiles()),
          runner,
          p.join(scratch.path, 'execution.lock'),
          queue: queue,
        );
        expect(await service.recover(), isFalse);
        await worker.terminate(checkpoint['pid'] as int);
        expect(await service.recover(), isTrue);
        expect(await service.recover(), isTrue);
        final state = await snapshot();
        final published =
            point == PublicationCheckpoint.filePublished ||
            point == PublicationCheckpoint.databaseCommitted;
        expect(state.owner, published ? pending : first);
        expect(
          await _fileSha(target),
          _sha(published ? _newBytes : _previousBytes),
        );
        final progress = (await queue.overview(id: batch.id))!.groups.single;
        expect(progress.total, 1);
        expect(progress.succeeded, published ? 1 : 0);
        expect(
          await service.pendingBatches(),
          published ? isEmpty : hasLength(1),
        );
        if (!published) {
          expect(state.intent, isNull);
          expect(state.job, 'queued');
          expect(await queue.retrySource(pending), state.attempt);
        }
        expect(
          runner.requests.any(
            (request) => request.executable.value.endsWith('yt-dlp.exe'),
          ),
          isFalse,
        );
        expect(
          await File(p.join(state.staging, 'origem.input')).exists(),
          isTrue,
        );
      },
      skip: skip,
    );
  }

  for (final junction in [false, true]) {
    test(
      '${junction ? 'H' : 'E/F'} protege backup quando o alvo é ocupado no intervalo',
      () async {
        final worker = await _Worker.start(
          database,
          pending,
          PublicationCheckpoint.previousMoved.name,
        );
        addTearDown(worker.close);
        expect((await worker.next())['barrier'], 'previousMoved');
        final Directory outside = await Directory(
          p.join(scratch.path, 'pasta isolada'),
        ).create();
        final sentinel = await File(
          p.join(outside.path, 'sentinela.txt'),
        ).writeAsString(_contender);
        if (junction) {
          final command = await Process.run(
            p.windows.join(
              Platform.environment['SystemRoot']!,
              'System32',
              'cmd.exe',
            ),
            ['/d', '/c', 'mklink', '/J', target, outside.path],
            runInShell: false,
          );
          expect(command.exitCode, 0);
        } else {
          await File(target).writeAsString(_contender, flush: true);
        }
        await worker.resume();
        expect(await worker.next(), {
          'result': 'blocked',
          'issue': 'uncertain',
        });
        final state = await snapshot();
        expect(state.job, 'interrupted');
        expect(state.status, 'interrupted');
        expect(state.owner, first);
        expect(state.ownerSha, _sha(_previousBytes));
        expect(
          await _fileSha(state.intent!['backup'] as String),
          _sha(_previousBytes),
        );
        expect(
          await _fileSha(state.intent!['stagedFile'] as String),
          _sha(_newBytes),
        );
        expect(
          await _fileSha(p.join(state.staging, 'origem.input')),
          _sha(_origin),
        );
        if (junction) {
          expect(
            await Directory(target).resolveSymbolicLinks(),
            await outside.resolveSymbolicLinks(),
          );
          expect(await sentinel.readAsString(), _contender);
          await Link(target).delete();
        } else {
          expect(await _fileSha(target), _sha(_contender));
        }
        await noReplay(state.attempt);
      },
      skip: skip,
    );
  }

  test(
    'G outro processo não renomeia nem troca as pastas protegidas',
    () async {
      final worker = await _Worker.start(
        database,
        pending,
        PublicationCheckpoint.intentPersisted.name,
      );
      addTearDown(worker.close);
      expect((await worker.next())['barrier'], 'intentPersisted');
      final before = await snapshot();
      final outsider = await Directory(
        p.join(scratch.path, 'outra pasta'),
      ).create();
      for (final path in [destination, before.staging]) {
        await expectLater(
          Directory(path).rename('$path-alterado'),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          outsider.rename(path),
          throwsA(isA<FileSystemException>()),
        );
      }
      await worker.resume();
      expect(await worker.next(), {'result': 'done', 'issue': null});
      final after = await snapshot();
      expect(after.owner, pending);
      expect(await _fileSha(target), _sha(_newBytes));
      expect(
        await _fileSha(after.intent!['backup'] as String),
        _sha(_previousBytes),
      );
    },
    skip: skip,
  );

  test(
    'I entrada alterada após confirmação impede progresso da substituição',
    () async {
      await File(target).writeAsString(_contender, flush: true);
      final worker = await _Worker.start(database, pending, '-');
      addTearDown(worker.close);
      expect(await worker.next(), {'result': 'blocked', 'issue': 'changed'});
      final state = await snapshot();
      expect(state.owner, first);
      expect(state.intent, isNull);
      expect(await _fileSha(target), _sha(_contender));
      await noReplay(state.attempt);
    },
    skip: skip,
  );

  test(
    'J falha real da transação preserva intenção e bloqueia outra tentativa',
    () async {
      final db = MediaDatabase.open(File(database));
      db.connection.execute('''
      CREATE TRIGGER test_artifact_receipt BEFORE INSERT ON artifact_attestations
      BEGIN SELECT RAISE(ABORT, 'fixture: confirmação interrompida'); END
    ''');
      db.close();
      final worker = await _Worker.start(database, pending, '-');
      addTearDown(worker.close);
      expect(await worker.next(), {'result': 'blocked', 'issue': 'database'});
      final state = await snapshot();
      expect(state.job, 'interrupted');
      expect(state.status, 'interrupted');
      expect(state.owner, first);
      expect(await _fileSha(target), _sha(_newBytes));
      expect(
        await _fileSha(state.intent!['backup'] as String),
        _sha(_previousBytes),
      );
      expect(
        await _fileSha(p.join(state.staging, 'origem.input')),
        _sha(_origin),
      );
      await noReplay(state.attempt);
    },
    skip: skip,
  );
}

final class _Worker {
  _Worker(this._process)
    : _lines = StreamIterator(
        _process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
      _errors = _process.stderr.transform(utf8.decoder).join();
  final Process _process;
  final StreamIterator<String> _lines;
  final Future<String> _errors;

  static Future<_Worker> start(String database, int job, String barrier) async {
    final executable =
        Platform.environment['MEDIAFLOW_P04_PUBLICATION_FIXTURE']!;
    final process = await Process.start(executable, [
      database,
      job.toString(),
      barrier,
    ], runInShell: false);
    return _Worker(process);
  }

  Future<Map<String, dynamic>> next() async {
    while (await _lines.moveNext().timeout(const Duration(seconds: 45))) {
      final line = _lines.current;
      final start = line.indexOf('{');
      if (start >= 0) {
        return jsonDecode(line.substring(start)) as Map<String, dynamic>;
      }
    }
    throw StateError('Worker encerrou sem resultado. ${await _errors}');
  }

  Future<void> resume() async {
    _process.stdin.writeln('continuar');
    await _process.stdin.flush();
  }

  Future<void> terminate(int owner) async {
    expect(owner, _process.pid);
    final dll = ffi.DynamicLibrary.open('kernel32.dll');
    final open = dll
        .lookupFunction<
          ffi.IntPtr Function(ffi.Uint32, ffi.Int32, ffi.Uint32),
          int Function(int, int, int)
        >('OpenProcess');
    final terminate = dll
        .lookupFunction<
          ffi.Int32 Function(ffi.IntPtr, ffi.Uint32),
          int Function(int, int)
        >('TerminateProcess');
    final wait = dll
        .lookupFunction<
          ffi.Uint32 Function(ffi.IntPtr, ffi.Uint32),
          int Function(int, int)
        >('WaitForSingleObject');
    final close = dll
        .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
          'CloseHandle',
        );
    final handle = open(0x100001, 0, owner);
    expect(handle, isNot(0));
    try {
      expect(wait(handle, 0), 0x102);
      expect(terminate(handle, 17), 1);
      expect(wait(handle, 5000), 0);
    } finally {
      close(handle);
    }
    expect(
      await _process.exitCode.timeout(const Duration(seconds: 10)),
      isNot(0),
    );
  }

  Future<void> close() async {
    _process.kill();
    await _process.exitCode;
    await _lines.cancel();
  }
}
