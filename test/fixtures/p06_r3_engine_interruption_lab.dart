import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_authorized_queue.dart';
import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/managed_bundle.dart';
import 'package:mediaflow/services/infrastructure/managed_update_recovery.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'current_test_program.dart';

enum _Point { staging, committing, committed }

const _unknown = 'conteúdo de identidade desconhecida';
const _package = 'package.bin';
final _kernel = ffi.DynamicLibrary.open('kernel32.dll');
final _openProcess = _kernel
    .lookupFunction<
      ffi.IntPtr Function(ffi.Uint32, ffi.Int32, ffi.Uint32),
      int Function(int, int, int)
    >('OpenProcess');
final _waitForProcess = _kernel
    .lookupFunction<
      ffi.Uint32 Function(ffi.IntPtr, ffi.Uint32),
      int Function(int, int)
    >('WaitForSingleObject');
final _closeProcess = _kernel
    .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
      'CloseHandle',
    );
final _workerMarker = RegExp(r'^WORKER (\d+)\r?$', multiLine: true);

Future<void> main(List<String> args) async {
  if (args.length != 1 && args.length != 3) {
    throw ArgumentError('Informe o host de processos Windows da fixture.');
  }
  final profile = Platform.environment['LOCALAPPDATA'];
  if (!Platform.isWindows ||
      profile == null ||
      profile != Platform.environment['MEDIAFLOW_P06_R3_PROFILE'] ||
      !isWithinTestTemp(profile) ||
      !p.windows.basename(profile).startsWith('mediaflow-p06-r3-')) {
    throw StateError('O laboratório exige um perfil temporário P06-R3.');
  }
  final runner = WindowsProcessRunner(
    launcher: WindowsPath.parse(p.absolute(args.first), localOnly: true),
  );
  if (args.length == 3) {
    stdout.writeln('WORKER $pid');
    await stdout.flush();
    await _Case(
      profile,
      runner,
      UpdateComponent.values.byName(args[1]),
      _Point.values.byName(args[2]),
    ).worker();
    return;
  }
  for (final component in UpdateComponent.values.where(
    (it) => it.engines.isNotEmpty,
  )) {
    for (final point in _Point.values) {
      final fixture = _Case(profile, runner, component, point);
      stdout.writeln(jsonEncode(await fixture.verify(args.first)));
    }
  }
}

final class _Case {
  _Case(String profile, this.runner, this.component, this.point)
    : database = p.join(
        profile,
        '${component.name}-${point.name}',
        'fixture.db',
      );

  final WindowsProcessRunner runner;
  final UpdateComponent component;
  final _Point point;
  final String database;
  SqliteManagedUpdates get store => SqliteManagedUpdates(database);
  WindowsPath get root => managedRoot(database);
  String get lockFile => p.join(p.dirname(database), 'execution.lock');
  ExecutionPipeline get pipeline => ExecutionPipeline(
    SqliteExecutionRepository(database),
    SqliteInfrastructureSettings(database),
    EngineManager(runner, const WindowsEngineFiles()),
    runner,
    lockFile,
    queue: SqliteAuthorizedQueue(database),
    recoverUpdates: () => recoverManagedUpdateStaging(store),
  );

  Future<void> _requireBlocked(ExecutionIssue reason) async {
    try {
      await pipeline.prepareDispatch(() async {});
    } on ExecutionFailure catch (error) {
      if (error.issue == reason) return;
      rethrow;
    }
    throw StateError('O callback do motor recebeu autorização indevida.');
  }

  Future<ManagedSelection> _selectionAfterProcessExit() async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await locked(() => store.selection(component));
      } on FileSystemException catch (error) {
        final lockStillHeld =
            error.osError?.errorCode == 33 &&
            error.path != null &&
            p.windows.equals(error.path!, lockFile);
        if (!lockStillHeld || attempt == 25) rethrow;
      } on DatabaseFailure catch (error) {
        final openingWhileReleasingWal =
            File(database).existsSync() &&
            (error.problem == DatabaseProblem.busy ||
                error.problem == DatabaseProblem.unavailable);
        if (!openingWhileReleasingWal || attempt == 25) rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  OfficialRelease release(String version) => (
    component: component,
    version: version,
    tag: version,
    publishedAt: DateTime.utc(2026),
    asset: null,
    sha256: null,
    size: null,
  );

  Future<T> locked<T>(Future<T> Function() action) async {
    final lock = await File(lockFile).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive, 0, 1);
      return await action();
    } finally {
      await lock.close();
    }
  }

  Future<ManagedBundle> writeBundle(
    UpdateDirectory directory,
    String version, {
    int? staged,
  }) async {
    final files = {
      for (final member in component.engines)
        member: await _member(directory, member.executable, version, staged),
    };
    return ManagedBundle(
      version,
      p.basename(directory.path.value),
      directory.physicalKey,
      'a' * 64,
      files,
    );
  }

  Future<ArtifactStamp> _member(
    UpdateDirectory directory,
    String name,
    String version,
    int? staged,
  ) async {
    await writeNewLocalFile(
      directory.file(name),
      Stream.value(utf8.encode('$name:$version')),
      register: staged == null
          ? null
          : (identity) => store.recordStagingFile(staged, name, identity),
    );
    return directory.withFile(name, (stamp) async => stamp);
  }

  Future<void> worker() => locked(
    () => withEngineActivity(database, () async {
      final expected = await store.selection(component);
      final path = WindowsPath.parse(p.join(root.value, 'bundle-candidate'));
      await withPinnedUpdateDirectory(path, (dir) async {
        final intent = await store.stage(
          release('2.0.0'),
          jsonEncode({
            'directory': 'bundle-candidate',
            'identity': dir.physicalKey,
          }),
        );
        await File(
          dir.file('unknown.txt').value,
        ).writeAsString(_unknown, flush: true);
        await writeNewLocalFile(
          dir.file(_package),
          _packageBytes(),
          register: (identity) =>
              store.recordStagingFile(intent, _package, identity),
        );
        final bundle = await writeBundle(dir, '2.0.0', staged: intent);
        await bundle.withVerified(root, (_) async {
          stdout.writeln('ACTIVATING');
          await stdout.flush();
          await store.activate(component, intent, bundle.encode(), expected);
          await _signalAndWait('COMMITTED');
        });
      }, create: true);
    }, updating: true),
  );

  Stream<List<int>> _packageBytes() async* {
    yield [1, 2, 3];
    if (point == _Point.staging) await _signalAndWait('STAGING');
    yield [4, 5, 6];
  }

  Future<Map<String, Object>> verify(String host) async {
    _check(!File(database).existsSync(), 'A fixture exige banco novo.');
    await File(database).parent.create(recursive: true);
    final db = MediaDatabase.open(File(database));
    try {
      // Sustenta a transação real de activate() até o observador ver sua trava SQLite.
      if (point == _Point.committing) {
        db.connection.execute('''
        CREATE TABLE r3_uncommitted_payload(value BLOB NOT NULL) STRICT;
        CREATE TRIGGER r3_hold_activation AFTER UPDATE OF state ON update_history
        WHEN NEW.state = 'activated' AND NEW.version = '2.0.0'
        BEGIN
          INSERT INTO r3_uncommitted_payload
          SELECT zeroblob(4096) FROM (
            WITH RECURSIVE pages(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM pages WHERE n<2048)
            SELECT n FROM pages
          );
          WITH RECURSIVE spin(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM spin WHERE n<1000000000)
          SELECT sum(n) FROM spin;
        END;
        ''');
      }
    } finally {
      db.close();
    }
    final old = await withPinnedUpdateDirectory(
      root,
      (dir) => withPinnedUpdateDirectory(
        WindowsPath.parse(p.join(dir.path.value, 'bundle-previous')),
        (directory) => writeBundle(directory, '1.0.0'),
        create: true,
      ),
      create: true,
    );
    await locked(() async {
      final intent = await store.stage(release('1.0.0'), '{}');
      await store.activate(component, intent, old.encode(), (
        active: null,
        previous: null,
      ));
    });

    final cancel = ProcessCancellation();
    final wal = File('$database-wal');
    final initialWalBytes = wal.existsSync() ? wal.lengthSync() : 0;
    var observed = false;
    var workerHandle = 0;
    var stdoutTail = '';
    Future<void>? observation;
    Future<void> checkCompetingWorker() async {
      try {
        await _requireBlocked(ExecutionIssue.busy);
        observed = true;
      } finally {
        cancel.cancel();
      }
    }

    Future<void> stopAfterWriter() async {
      for (var attempt = 0; !observed && attempt < 150; attempt++) {
        final observer = sqlite3.open(database);
        try {
          observer.execute('BEGIN IMMEDIATE; ROLLBACK;');
        } on SqliteException catch (error) {
          if (error.resultCode != 5) rethrow;
          // Somente o trigger de ativação grava páginas suficientes para
          // expandir o WAL antes do commit. A trava de abertura não basta.
          if (wal.existsSync() && wal.lengthSync() > initialWalBytes + 65536) {
            observed = true;
            cancel.cancel();
          }
        } finally {
          observer.close();
        }
        if (!observed) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
    }

    late final ProcessReport result;
    try {
      result = await runner.run(
        ProcessRequest(
          executable: WindowsPath.parse(
            Platform.resolvedExecutable,
            localOnly: true,
          ),
          workingDirectory: WindowsPath.parse(
            p.dirname(database),
            localOnly: true,
          ),
          arguments: [...currentTestProgram, host, component.name, point.name],
          timeout: const Duration(seconds: 30),
        ),
        cancellation: cancel,
        onOutput: (chunk) {
          if (chunk.channel != OutputChannel.stdout ||
              stdoutTail.length > 256) {
            return;
          }
          stdoutTail += chunk.text;
          final worker = _workerMarker.firstMatch(stdoutTail);
          if (workerHandle == 0 && worker != null) {
            workerHandle = _openProcess(0x00100000, 0, int.parse(worker[1]!));
          }
          if (workerHandle == 0) return;
          if (point == _Point.committing && stdoutTail.contains('ACTIVATING')) {
            observation ??= stopAfterWriter();
          } else if (point == _Point.staging &&
              stdoutTail.contains('STAGING')) {
            observation ??= checkCompetingWorker();
          } else if (point == _Point.committed &&
              stdoutTail.contains('COMMITTED')) {
            observed = true;
            cancel.cancel();
          }
        },
      );
      await observation;
      _check(
        workerHandle != 0 &&
            observed &&
            result.outcome == ProcessOutcome.cancelled,
        'Trabalhador não atingiu a fronteira esperada: ${result.diagnostic} ${result.stderr}',
      );
      final elapsed = Stopwatch()..start();
      var signalled = _waitForProcess(workerHandle, 0);
      while (signalled == 0x102 &&
          elapsed.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        signalled = _waitForProcess(workerHandle, 0);
      }
      _check(
        signalled == 0,
        'O Windows não confirmou o término do trabalhador.',
      );
    } finally {
      if (workerHandle != 0) _closeProcess(workerHandle);
    }

    final before = await _selectionAfterProcessExit();
    final candidate = Directory(p.join(root.value, 'bundle-candidate'));
    final known = File(p.join(candidate.path, _package));
    final unknown = File(p.join(candidate.path, 'unknown.txt'));
    _check(
      known.lengthSync() == (point == _Point.staging ? 3 : 6),
      'Staging registrado deve existir antes da recuperação.',
    );
    _check(
      await pipeline.recover() && await pipeline.recover(),
      'Recuperação repetida precisa concluir.',
    );
    final after = await store.selection(component);
    _check(
      before == after &&
          !known.existsSync() &&
          unknown.readAsStringSync() == _unknown,
      'Recuperação mudou a seleção ou a identidade do staging.',
    );
    await old.withVerified(root, (_) async {});
    final bundle = ManagedBundle.decode(component, after.active!);
    final committed = point == _Point.committed;
    _check(
      bundle.version == (committed ? '2.0.0' : '1.0.0') &&
          after.previous == (committed ? old.encode() : null),
      'Seleção ou versão anterior divergente.',
    );
    await bundle.withVerified(root, (_) async {});
    final integrity = MediaDatabase.open(File(database));
    try {
      final sql = integrity.connection;
      final history = sql
          .select("SELECT state FROM update_history WHERE version='2.0.0'")
          .single['state'];
      _check(
        history == (committed ? 'activated' : 'interrupted') &&
            sql.select('PRAGMA integrity_check').single.values.single == 'ok' &&
            sql.select('PRAGMA foreign_key_check').isEmpty,
        'Histórico ou integridade inconsistentes.',
      );
      if (point == _Point.committing) {
        _check(
          sql.select('SELECT 1 FROM r3_uncommitted_payload LIMIT 1').isEmpty,
          'SQLite conservou alterações do trigger sem commit.',
        );
      }
      if (point == _Point.staging) {
        sql.execute('''
        INSERT INTO videos (youtube_id,title) VALUES ('12345678901','Legendas de teste');
        INSERT INTO subtitle_attempts (youtube_id,format,mode,destination,intent,state,created_at,updated_at)
          VALUES ('12345678901','srt','separate','fixture','intenção ambígua','publishing',10,10);
        ''');
      }
    } finally {
      integrity.close();
    }
    if (point == _Point.staging) {
      await _requireBlocked(ExecutionIssue.uncertain);
      _check(
        await store.selection(component) == after,
        'O bloqueio alterou a seleção do conjunto gerenciado.',
      );
    }
    return {
      'component': component.name,
      'checkpoint': point.name,
      'activeBeforeRecovery': bundle.version,
      'activeAfterRecovery': bundle.version,
      'previousPreserved': true,
      'knownPackageRemoved': true,
      'unknownFilePreserved': true,
      'processExitObserved': true,
      if (point == _Point.staging) 'competingInstanceBlocked': true,
      if (point == _Point.staging) 'uncertainPublicationBlocked': true,
      if (point == _Point.committing) 'uncommittedWalObserved': true,
      'membersVerifiedTogether': bundle.files.length,
      'result': 'PASS',
    };
  }
}

Future<Never> _signalAndWait(String marker) async {
  stdout.writeln(marker);
  await stdout.flush();
  await Future<void>.delayed(const Duration(seconds: 40));
  throw StateError('O trabalhador deveria ter sido interrompido.');
}

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}
