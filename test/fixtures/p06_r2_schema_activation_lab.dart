// A migração v16 pertence apenas ao binário Windows compilado para este ensaio.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/services/infrastructure/application_database_evolution.dart';
import 'package:mediaflow/services/infrastructure/application_update_journal.dart';
import 'package:mediaflow/services/infrastructure/application_updates.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'current_test_program.dart';

const _success = r'C:\fixture-p06-r2-original';
const _failure = r'C:\fixture-p06-r2-failure';
const _interruption = r'C:\fixture-p06-r2-interrupt';
const _later = r'C:\fixture-p06-r2-later';
const _productionSchema = 15;
const _fixtureSchema = 16;

Future<void> main(List<String> args) async {
  final local = Platform.environment['LOCALAPPDATA'];
  if (local == null ||
      local != Platform.environment['MEDIAFLOW_P06_R2_PROFILE'] ||
      !isWithinTestTemp(local) ||
      !p.windows.basename(local).startsWith('mediaflow-p06-r2-schema-')) {
    throw StateError('O perfil sintético precisa ser um diretório temporário.');
  }
  final dbPath = p.join(local, 'MediaFlow', 'data', 'mediaflow.db');
  final runner = WindowsProcessRunner(launcher: _windows(args[1]));
  if (args.first == '--complete') {
    final updater = ApplicationUpdates(dbPath, const _LocalRelease(), runner);
    stdout.writeln('ACTIVATED ${await updater.completePending()}');
    return;
  }
  _require(
    args.length == 4 &&
        {'success', 'failure', 'interrupt'}.contains(args.first),
    'Argumentos inválidos.',
  );
  final scenario = args.first;
  final source = File(dbPath);
  final installer = _windows(args[3]);
  final candidate = File(p.absolute(args[2]));
  final updater = ApplicationUpdates(dbPath, _LocalRelease(candidate), runner);
  _require(!await source.exists(), 'O banco da fixture precisa ser novo.');
  final original = MediaDatabase.open(source);
  try {
    _require(
      original.versions.schemaVersion == _productionSchema,
      'Esquema de origem incorreto.',
    );
    original.connection.execute('INSERT INTO settings VALUES (?, ?)', [
      'destination',
      switch (scenario) {
        'success' => _success,
        'failure' => _failure,
        _ => _interruption,
      },
    ]);
  } finally {
    original.close();
  }
  final originalHash = await _hash(source);
  final release = (
    component: UpdateComponent.mediaFlow,
    version: '0.1.2',
    tag: 'v0.1.2',
    publishedAt: DateTime.utc(2026),
    asset: 'MediaFlow-Windows-x64.zip',
    sha256: await _hash(candidate),
    size: await candidate.length(),
  );
  await _held(
    updater,
    () => updater.prepareWhileHeld(
      release,
      '0.1.0',
      ProcessCancellation(),
      (_, _) {},
      installedExecutable: installer,
    ),
  );
  if (scenario == 'interrupt') {
    await _verifyInterruption(updater, runner, args[1], source, originalHash);
    return;
  }
  final report = await runner.run(
    ProcessRequest(
      executable: _windows(Platform.resolvedExecutable),
      workingDirectory: _windows(Directory.current.path),
      arguments: [...currentTestProgram, '--complete', _windows(args[1]).value],
      timeout: const Duration(seconds: 140),
    ),
  );
  final state = (await updater.journal.read())!;
  final selection = await updater.journal.activeDatabase();
  _require(
    report.outcome == ProcessOutcome.exited && report.exitCode == 0,
    'O trabalhador não terminou. ${report.diagnostic} ${state.phase.name}',
  );
  _require(
    await _hash(source) == originalHash,
    'O banco original foi alterado.',
  );
  final reportData = {
    'scenario': scenario,
    'originalSchema': _productionSchema,
    'originalSha256': originalHash,
    'originalDataPreserved': true,
    'journal': state.phase.name,
    'result': 'PASS',
  };
  if (scenario == 'failure') {
    final failed = await updater.journal.operationalState();
    _require(
      report.stdout.contains('ACTIVATED false') &&
          state.phase == ApplicationUpdatePhase.openingFailed &&
          state.active == null &&
          selection == null &&
          state.previous != null &&
          failed.activation == null &&
          failed.databases.candidate?.schema == _productionSchema,
      'Migração com falha: fase ${state.phase.name}, esquema ativo ${selection?.schema}, esquema preparado ${failed.databases.candidate?.schema}.',
    );
    stdout.writeln(jsonEncode(reportData));
    return;
  }
  _require(
    report.stdout.contains('ACTIVATED true') &&
        state.phase == ApplicationUpdatePhase.confirmed &&
        state.active != null &&
        selection?.schema == _fixtureSchema,
    'A seleção precisa vincular pacote e banco v15.',
  );
  final evolved = File(
    await ApplicationDatabaseEvolution(dbPath).openSelected(selection!),
  );
  await _verifyActivated(updater, runner, installer, evolved, state, selection);
  stdout.writeln(
    jsonEncode({
      ...reportData,
      'selectedSchema': selection.schema,
      'selectedSha256AfterWrite': await _hash(evolved),
      'incompatibleRollbackRejected': true,
      'olderLauncherDelegated': true,
    }),
  );
}

Future<void> _verifyInterruption(
  ApplicationUpdates updater,
  ProcessRunner runner,
  String host,
  File source,
  String originalHash,
) async {
  final cancellation = ProcessCancellation();
  var ended = false;
  final worker = runner
      .run(
        ProcessRequest(
          executable: _windows(Platform.resolvedExecutable),
          workingDirectory: _windows(Directory.current.path),
          arguments: [
            ...currentTestProgram,
            '--complete',
            _windows(host).value,
          ],
          timeout: const Duration(seconds: 140),
        ),
        cancellation: cancellation,
      )
      .whenComplete(() => ended = true);
  var sawWrite = false;
  while (!ended) {
    final observed = await updater.journal.operationalState();
    final proof = observed.databases.candidate;
    if (observed.selection.phase == ApplicationUpdatePhase.migrating &&
        proof != null &&
        await File(
          p.join(source.parent.path, '${proof.name}-journal'),
        ).exists()) {
      sawWrite = true;
      cancellation.cancel();
      break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 75));
  }
  final report = await worker;
  _require(
    sawWrite && report.outcome == ProcessOutcome.cancelled,
    'O processo deve ser encerrado durante a transação da migração. ${report.diagnostic}',
  );
  _require(
    !await _recoverAfterInterruptedWorker(updater),
    'A recuperação abriu uma candidata.',
  );
  final after = await updater.journal.operationalState();
  _require(
    after.selection.phase == ApplicationUpdatePhase.openingFailed &&
        after.databases.active == null &&
        after.activation == null &&
        after.databases.candidate?.schema == _productionSchema &&
        await _hash(source) == originalHash,
    'A interrupção precisa manter o perfil original e invalidar a tentativa.',
  );
  stdout.writeln(
    jsonEncode({
      'scenario': 'interrupt',
      'before': 'migrating',
      'after': after.selection.phase.name,
      'observedRollbackJournalBeforeCancellation': true,
      'processOutcome': report.outcome.name,
      'originalSchema': _productionSchema,
      'originalSha256': originalHash,
      'result': 'PASS',
    }),
  );
}

Future<bool> _recoverAfterInterruptedWorker(ApplicationUpdates updater) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await updater.completePending();
    } on FileSystemException catch (error) {
      final lockStillHeld =
          error.osError?.errorCode == 33 &&
          error.path != null &&
          p.windows.equals(error.path!, updater.lockPath);
      if (!lockStillHeld || attempt == 50) rethrow;
      // A Job Object já encerrou o trabalhador. O Windows ainda pode estar
      // fechando os handles do perfil antes da tentativa de recuperação.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

Future<void> _verifyActivated(
  ApplicationUpdates updater,
  ProcessRunner runner,
  WindowsPath installer,
  File evolved,
  ApplicationUpdateRecord state,
  ApplicationDatabaseProof selection,
) async {
  final db = sqlite3.open(evolved.path);
  try {
    _require(
      db.select('PRAGMA integrity_check').single.values.single == 'ok' &&
          db.select('PRAGMA foreign_key_check').isEmpty,
      'A cópia migrada deve estar íntegra.',
    );
    _require(_value(db) == _success, 'O dado original precisa sobreviver.');
    db.execute('UPDATE settings SET value=? WHERE key=?', [
      _later,
      'destination',
    ]);
  } finally {
    db.close();
  }
  final changedDigest = await _hash(evolved);
  var incompatible = false;
  try {
    await _held(updater, updater.requestRollbackWhileHeld);
  } on UpdateFailure catch (error) {
    if (error.problem != UpdateProblem.incompatible) rethrow;
    incompatible = true;
  }
  _require(
    incompatible &&
        await updater.journal.activeDatabase() == selection &&
        (await updater.journal.read())?.active == state.active &&
        await _hash(evolved) == changedDigest,
    'Rollback incompatível deve preservar o banco com dados posteriores.',
  );
  final reopened = await runner.run(
    ProcessRequest(
      executable: installer,
      workingDirectory: _windows(p.dirname(installer.value)),
      arguments: const [],
      timeout: const Duration(seconds: 75),
    ),
  );
  _require(
    reopened.outcome == ProcessOutcome.exited && reopened.exitCode == 0,
    'O lançador anterior precisa delegar para o novo conjunto.',
  );
  final read = sqlite3.open(evolved.path, mode: OpenMode.readOnly);
  try {
    _require(
      _value(read) == _later,
      'A abertura precisa preservar o dado posterior.',
    );
  } finally {
    read.close();
  }
}

Object? _value(Database db) => db.select(
  'SELECT value FROM settings WHERE key=?',
  ['destination'],
).single['value'];

Future<void> _held(
  ApplicationUpdates updater,
  Future<void> Function() action,
) async {
  for (var attempt = 0; ; attempt++) {
    final lock = await File(updater.lockPath).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive, 0, 1);
      return await action();
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 33 || attempt == 50) rethrow;
    } finally {
      await lock.close();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

WindowsPath _windows(String path) =>
    WindowsPath.parse(p.absolute(path), localOnly: true);

Future<String> _hash(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

void _require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

final class _LocalRelease implements ReleaseSource {
  const _LocalRelease([this.archive]);
  final File? archive;

  @override
  Future<OfficialRelease?> latest(
    UpdateComponent component,
    ProcessCancellation signal,
  ) async => null;

  @override
  Future<void> download(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress,
  ) async {
    await archive!.copy(output.path);
  }

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) async => throw StateError('Fixture de pacote do aplicativo.');
}
