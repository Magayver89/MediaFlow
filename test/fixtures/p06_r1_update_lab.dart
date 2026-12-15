// Laboratório local. Os ZIPs são fixtures e nunca são tratados como releases.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/services/infrastructure/application_bundle.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/application_update_journal.dart';
import 'package:mediaflow/services/infrastructure/application_updates.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

import 'current_test_program.dart';

RandomAccessFile? _simulatedWindow;

Future<void> main(List<String> args) async {
  if (args.length == 2 && args.first == '--interrupt-staging') {
    await _interruptibleStaging(args.last);
    return;
  }
  if (args.length == 3 && args.first == '--complete-fixture') {
    final directory = _isolatedStartupDirectory();
    final expected = directory == null
        ? null
        : p.join(directory, 'MediaFlow', 'data', 'mediaflow.db');
    _verify(
      expected != null && p.equals(expected, args[1]),
      'Perfil do processo isolado',
    );
    final runner = WindowsProcessRunner(
      launcher: WindowsPath.parse(args[2], localOnly: true),
    );
    final updates = ApplicationUpdates(
      args[1],
      _FixtureArchive(File(args[1])),
      _ObservedHealth(runner),
      checkpoint: (point) async => stderr.writeln(point.name),
    );
    _verify(
      await updates.completePending(),
      'A candidata comprovou a abertura operacional',
    );
    return;
  }
  if (!{3, 5, 6}.contains(args.length)) {
    stderr.writeln(
      'Informe o host, o ZIP de fixture e sua versão. Um segundo par ZIP/versão é opcional.',
    );
    exitCode = 2;
    return;
  }
  final root = await Directory.systemTemp.createTemp('mediaflow-p06-r1-lab-');
  try {
    final startup = _isolatedStartupDirectory();
    final path = startup == null
        ? p.join(root.path, 'lab.db')
        : p.join(startup, 'MediaFlow', 'data', 'mediaflow.db');
    await File(path).parent.create(recursive: true);
    final database = MediaDatabase.open(File(path));
    database.connection.execute(
      "INSERT INTO settings VALUES('destination','C:\\p06-r1-fixture')",
    );
    database.close();
    final host = WindowsPath.parse(args[0], localOnly: true);
    final runner = WindowsProcessRunner(launcher: host);
    final origin = args.length == 6
        ? WindowsPath.parse(args[5], localOnly: true)
        : null;
    final first = origin == null
        ? await _activate(path, runner, host, args[1], args[2], '0.0.0')
        : await _activate(
            path,
            runner,
            host,
            args[3],
            args[4],
            args[2],
            installedExecutable: origin,
          );
    _verify(
      (await first.journal.read())?.phase == ApplicationUpdatePhase.confirmed,
      'Saúde do primeiro pacote',
    );
    final initial = (await first.journal.read())!.active!;
    if (!await File(
      p.join(first.versions.value, initial.directory, 'MediaFlow.exe'),
    ).exists()) {
      throw StateError('Executável ativo ausente');
    }
    stdout.writeln(
      startup == null
          ? 'Pacote completo aprovado na saúde real com abertura simulada.'
          : 'Pacote completo ativado com saúde e abertura operacional reais.',
    );
    if (origin != null) {
      if (startup != null) {
        final launch = await runner.run(
          ProcessRequest(
            executable: origin,
            arguments: const [],
            workingDirectory: WindowsPath.parse(p.dirname(origin.value)),
            timeout: const Duration(seconds: 40),
          ),
        );
        _verify(
          launch.outcome == ProcessOutcome.exited && launch.exitCode == 0,
          'A versão anterior aguardou confirmação da janela atualizada',
        );
        stdout.writeln(
          'Inicialização normal confirmou o primeiro frame da nova versão.',
        );
      }
      final previous = (await first.journal.read())!.previous;
      _verify(
        previous != null,
        'Instalação original preservada na primeira troca',
      );
      await _waitForFixtureExit(
        () => _held(first, first.requestRollbackWhileHeld),
      );
      await _waitForFixtureExit(() => _completeFixture(first, runner, host));
      final state = (await first.journal.read())!;
      _verify(
        state.phase == ApplicationUpdatePhase.rolledBack &&
            state.active == previous,
        'Rollback para a instalação original',
      );
      stdout.writeln(
        'Primeira instalação revertida para o conjunto original atestado.',
      );
      await _activate(
        path,
        const _StaleHealth(),
        host,
        args[3],
        args[4],
        args[2],
        rejected: true,
      );
      await _verifyBadPackage(path, runner, args[3], args[4], args[2]);
      await _verifyOlderSchema(root, origin, args[2]);
      if (startup != null) {
        await _verifyOperationalFailure(
          root,
          path,
          runner,
          host,
          args[3],
          args[4],
          args[2],
        );
      }
    } else if (args.length == 5) {
      final second = await _activate(
        path,
        runner,
        host,
        args[3],
        args[4],
        args[2],
      );
      _verify(
        (await second.journal.read())?.previous == initial,
        'Pacote anterior preservado',
      );
      await _held(second, second.requestRollbackWhileHeld);
      await _completeFixture(second, runner, host);
      final state = (await second.journal.read())!;
      _verify(
        state.phase == ApplicationUpdatePhase.rolledBack &&
            state.active == initial,
        'Rollback confirmado',
      );
      stdout.writeln(
        'Restauração binária concluída após nova verificação de saúde.',
      );
    }
    final finalDatabase = MediaDatabase.open(File(path));
    try {
      _verify(
        finalDatabase.connection
                .select('SELECT * FROM settings')
                .single['value'] ==
            r'C:\p06-r1-fixture',
        'Dados do perfil preservados',
      );
    } finally {
      finalDatabase.close();
    }
    stdout.writeln('Perfil temporário e esquema preservados.');
    await _verifyInterruptedCleanup(root, runner);
  } finally {
    await root.delete(recursive: true);
  }
}

final class _ObservedHealth implements ProcessRunner {
  const _ObservedHealth(this.runner);
  final ProcessRunner runner;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    final report = await runner.run(
      request,
      cancellation: cancellation,
      onOutput: onOutput,
    );
    stderr.writeln(
      'Saúde: ${report.diagnostic}; prova=${report.stdout.contains("MEDIAFLOW_HEALTH")}',
    );
    return report;
  }
}

Future<void> _verifyOperationalFailure(
  Directory root,
  String database,
  ProcessRunner runner,
  WindowsPath host,
  String zip,
  String version,
  String installed,
) async {
  final alternate = await Directory(p.join(root.path, 'alternate')).create();
  MediaDatabase.open(
    File(p.join(alternate.path, 'MediaFlow', 'data', 'mediaflow.db')),
  ).close();
  final archive = File(p.absolute(zip));
  final release = await _fixtureRelease(archive, version);
  for (final loseProof in [false, true]) {
    var reachedOperationalLaunch = false;
    final updater = ApplicationUpdates(
      database,
      _FixtureArchive(archive),
      runner,
      operationalLauncher:
          (executable, challenge, nativeVersion, schema) async {
            reachedOperationalLaunch = true;
            final proof = operationalProof(challenge, nativeVersion, schema);
            final process = await Process.start(
              executable.value,
              ['--mediaflow-update-start', challenge],
              workingDirectory: p.dirname(executable.value),
              environment: loseProof
                  ? null
                  : {
                      'LOCALAPPDATA': alternate.path,
                      'APPDATA': p.join(alternate.path, 'roaming'),
                    },
            );
            await process.stdin.close();
            var ended = false;
            var consumed = 0;
            final errors = process.stderr.drain<void>();
            final output = process.stdout
                .takeWhile((chunk) => (consumed += chunk.length) <= 4096)
                .transform(utf8.decoder)
                .transform(const LineSplitter());
            try {
              if (loseProof) {
                await output
                    .firstWhere((line) => line == proof)
                    .timeout(const Duration(seconds: 25));
                _verify(
                  process.kill(),
                  'Encerramento real após a janela operacional',
                );
                await process.exitCode.timeout(const Duration(seconds: 5));
                ended = true;
              } else {
                final lines = await output.toList().timeout(
                  const Duration(seconds: 25),
                );
                final code = await process.exitCode.timeout(
                  const Duration(seconds: 5),
                );
                ended = true;
                _verify(
                  code == 3 && !lines.contains(proof),
                  'Perfil sintético diferente não produziu confirmação',
                );
              }
            } finally {
              if (!ended) process.kill();
              await errors.timeout(const Duration(seconds: 5));
            }
            if (!loseProof) throw const UpdateFailure(UpdateProblem.health);
            // A confirmação chegou no pipe. A janela não está mais viva no CAS.
          },
    );
    final previous = (await updater.journal.read())!.active;
    await _waitForFixtureExit(
      () => _held(
        updater,
        () => updater.prepareWhileHeld(
          release,
          installed,
          ProcessCancellation(),
          (_, _) {},
        ),
      ),
    );
    final expected = (await updater.journal.read())!.candidate!;
    _verify(
      !await updater.completePending(),
      'Operação incompleta não delegou execução',
    );
    final failed = (await updater.journal.read())!;
    _verify(
      reachedOperationalLaunch &&
          failed.phase == ApplicationUpdatePhase.openingFailed &&
          failed.active == previous &&
          failed.candidate == expected &&
          await updater.journal.pending(),
      'Falha ou perda comunicada preservou seleção e bloqueou a fila',
    );
    _verify(
      await applicationDatabaseSchema(database) == mediaMigrations.last.version,
      'Banco de ensaio preservado',
    );
    // A reabertura lê a decisão durável sem repetir a candidata que falhou.
    _verify(!await updater.completePending(), 'Falha durável após reabertura');
    stdout.writeln(
      loseProof
          ? 'Candidata real abriu a janela e foi encerrada antes da confirmação no diário.'
          : 'Candidata real passou na saúde, recusou um perfil sintético diferente e preservou a versão anterior.',
    );
    await _waitForFixtureExit(updater.restoreFromRecovery);
    await _waitForFixtureExit(() => _completeFixture(updater, runner, host));
    _verify(
      (await updater.journal.read())?.active == previous,
      'Versão anterior reaberta',
    );
  }
}

String? _isolatedStartupDirectory() {
  final directory = Platform.environment['MEDIAFLOW_P06_R1_STARTUP_LOCAL'];
  if (directory != null) {
    _verify(
      directory == Platform.environment['LOCALAPPDATA'] &&
          isWithinTestTemp(directory) &&
          p.windows.basename(directory).startsWith('mediaflow-p06-r1-start-'),
      'Perfil de inicialização isolado',
    );
  }
  return directory;
}

Future<void> _completeFixture(
  ApplicationUpdates updater,
  ProcessRunner runner,
  WindowsPath host,
) async {
  if (_isolatedStartupDirectory() == null) {
    try {
      await updater.completePending();
    } finally {
      await _simulatedWindow?.close();
      _simulatedWindow = null;
    }
    return;
  }
  // O host vincula a janela de ensaio e seus descendentes ao processo de teste.
  final report = await runner.run(
    ProcessRequest(
      executable: WindowsPath.parse(Platform.resolvedExecutable),
      arguments: [
        ...currentTestProgram,
        '--complete-fixture',
        updater.database,
        host.value,
      ],
      workingDirectory: WindowsPath.parse(Directory.current.path),
      timeout: const Duration(seconds: 90),
    ),
  );
  _verify(
    report.outcome == ProcessOutcome.exited && report.exitCode == 0,
    'Ativação operacional em processo isolado: ${report.diagnostic}; '
    'fase ${(await updater.journal.read())?.phase.name}. ${report.stderr.trim()}',
  );
}

Future<void> _verifyOlderSchema(
  Directory root,
  WindowsPath original,
  String version,
) async {
  final file = File(p.join(root.path, 'compatibility', 'v13.db'));
  final db = MediaDatabase.open(
    file,
    migrations: mediaMigrations.take(13).toList(),
  );
  try {
    db.connection.execute('INSERT INTO settings VALUES (?, ?)', [
      'destination',
      r'C:\p06-r1-fixture',
    ]);
  } finally {
    db.close();
  }
  final before = await sha256.bind(file.openRead()).first;
  final runner = _NeverLaunch();
  final updates = ApplicationUpdates(file.path, _FixtureArchive(file), runner);
  final candidate = await withPinnedUpdateDirectory(
    updates.versions,
    (_) => preserveInstalledApplication(
      original,
      updates.versions,
      version,
      mediaMigrations.last.version,
      registerStage: updates.journal.registerStage,
      registerEntry: updates.journal.registerEntry,
    ),
    create: true,
  );
  await updates.journal.change(ApplicationUpdatePhase.idle, (
    phase: ApplicationUpdatePhase.waiting,
    active: null,
    previous: null,
    candidate: candidate,
    rollback: false,
  ));
  await updates.completePending();
  final recovered = (await updates.journal.read())!;
  _verify(
    !runner.called &&
        recovered.phase == ApplicationUpdatePhase.recovery &&
        recovered.active == null &&
        recovered.candidate == candidate &&
        await sha256.bind(file.openRead()).first == before &&
        await applicationDatabaseSchema(file.path) == 13,
    'Esquema v13 e intenção preservados, sem ativação ou migração',
  );
  stdout.writeln(
    'Esquema v13 preenchido preservado pela recusa de pacote sem compatibilidade declarada.',
  );
}

final class _NeverLaunch implements ProcessRunner {
  bool called = false;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    called = true;
    return const ProcessReport(ProcessOutcome.startFailed);
  }
}

Future<void> _verifyBadPackage(
  String database,
  ProcessRunner runner,
  String zip,
  String version,
  String installed,
) async {
  final file = File(p.absolute(zip));
  final updates = ApplicationUpdates(database, _FixtureArchive(file), runner);
  final previous = (await updates.journal.read())!.active;
  final release = (
    component: UpdateComponent.mediaFlow,
    version: version,
    tag: 'v$version',
    publishedAt: DateTime.utc(2026),
    asset: 'MediaFlow-Windows-x64.zip',
    sha256: '0' * 64,
    size: await file.length(),
  );
  try {
    await _held(
      updates,
      () => updates.prepareWhileHeld(
        release,
        installed,
        ProcessCancellation(),
        (_, _) {},
      ),
    );
    throw StateError('Pacote com hash divergente aceito');
  } on UpdateFailure catch (error) {
    _verify(
      error.problem == UpdateProblem.integrity,
      'Hash divergente recusado',
    );
  }
  final observed = (await updates.journal.read())!;
  _verify(
    observed.active == previous && !await updates.journal.pending(),
    'Pacote inválido preservou a versão ativa',
  );
  stdout.writeln('Pacote com hash divergente recusado antes da ativação.');
}

Future<void> _waitForFixtureExit(Future<void> Function() call) async {
  // A Job Object termina a janela da fixture após o retorno do lançador.
  for (var attempt = 0; ; attempt++) {
    try {
      await call();
      return;
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode != 33 || attempt == 30) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

Future<ApplicationUpdates> _interruptibleStaging(String database) async {
  final updates = ApplicationUpdates(
    database,
    _FixtureArchive(File(database)),
    WindowsProcessRunner(
      launcher: WindowsPath.parse(Platform.resolvedExecutable),
    ),
  );
  final stage = WindowsPath.parse(
    p.join(updates.versions.value, 'app-fixture'),
  );
  await _held(updates, () async {
    await updates.journal.change(ApplicationUpdatePhase.idle, (
      phase: ApplicationUpdatePhase.preparing,
      active: null,
      previous: null,
      candidate: null,
      rollback: false,
    ));
    await withPinnedUpdateDirectory(
      updates.versions,
      (_) => withPinnedUpdateDirectory(stage, (folder) async {
        await updates.journal.registerStage('app-fixture', folder.physicalKey);
        await writeNewLocalFile(folder.file('foreign.txt'), Stream.value([9]));
        await writeNewLocalFile(
          folder.file('download.bin'),
          (() async* {
            yield [1, 2, 3];
            stdout.writeln('STAGING_REGISTERED');
            await stdout.flush();
            await Future<void>.delayed(const Duration(minutes: 2));
          })(),
          register: (id) =>
              updates.journal.registerEntry('app-fixture', 'download.bin', id),
        );
      }, create: true),
      create: true,
    );
  });
  return updates;
}

Future<void> _verifyInterruptedCleanup(
  Directory root,
  ProcessRunner runner,
) async {
  final profile = await Directory(p.join(root.path, 'interrupted')).create();
  final database = p.join(profile.path, 'lab.db');
  MediaDatabase.open(File(database)).close();
  final stop = ProcessCancellation();
  var ready = false;
  final result = await runner.run(
    ProcessRequest(
      executable: WindowsPath.parse(Platform.resolvedExecutable),
      arguments: [...currentTestProgram, '--interrupt-staging', database],
      workingDirectory: WindowsPath.parse(Directory.current.path),
      timeout: const Duration(seconds: 30),
    ),
    cancellation: stop,
    onOutput: (output) {
      if (output.text.contains('STAGING_REGISTERED')) {
        ready = true;
        stop.cancel();
      }
    },
  );
  _verify(
    ready && result.outcome == ProcessOutcome.cancelled,
    'Processo interrompido durante escrita em staging',
  );
  final updates = ApplicationUpdates(
    database,
    _FixtureArchive(File(database)),
    runner,
  );
  _verify(
    (await updates.journal.read())?.phase == ApplicationUpdatePhase.preparing,
    'Intenção anterior à interrupção preservada',
  );
  await updates.completePending();
  final stage = p.join(updates.versions.value, 'app-fixture');
  _verify(
    !await File(p.join(stage, 'download.bin')).exists() &&
        (await File(p.join(stage, 'foreign.txt')).readAsBytes()).single == 9,
    'Recuperação removeu só o parcial atestado',
  );
  stdout.writeln(
    'Interrupção real em staging recuperada com arquivo desconhecido preservado.',
  );
}

Future<ApplicationUpdates> _activate(
  String database,
  ProcessRunner runner,
  WindowsPath host,
  String zip,
  String version,
  String installed, {
  WindowsPath? installedExecutable,
  bool rejected = false,
}) async {
  final file = File(p.absolute(zip));
  final source = _FixtureArchive(file);
  final updates = _isolatedStartupDirectory() == null
      ? ApplicationUpdates(
          database,
          source,
          runner,
          operationalLauncher: (_, _, _, _) async {
            final window = await File(
              p.join(p.dirname(database), 'execution.lock'),
            ).open(mode: FileMode.append);
            _simulatedWindow = window;
            await window.lock(FileLock.shared, 2, 3);
          },
        )
      : ApplicationUpdates(database, source, runner);
  final previous = (await updates.journal.read())?.active;
  final release = await _fixtureRelease(file, version);
  await _held(
    updates,
    () => updates.prepareWhileHeld(
      release,
      installed,
      ProcessCancellation(),
      (_, _) {},
      installedExecutable: installedExecutable,
    ),
  );
  final observer = await File(updates.lockPath).open(mode: FileMode.append);
  try {
    await observer.lock(FileLock.shared, 2, 3);
    var blocked = false;
    try {
      await updates.completePending();
    } on FileSystemException {
      blocked = true;
    }
    _verify(blocked, 'A guarda de janela impediu ativação');
    _verify(
      (await updates.journal.read())?.phase == ApplicationUpdatePhase.waiting,
      'Intenção preservada',
    );
  } finally {
    await observer.close();
  }
  if (rejected) {
    await updates.completePending();
  } else {
    await _completeFixture(updates, runner, host);
  }
  final state = (await updates.journal.read())!;
  if (rejected) {
    _verify(
      state.phase == ApplicationUpdatePhase.recovery &&
          state.active == previous &&
          previous != null,
      'Saúde antiga recusada e seleção anterior preservada',
    );
    stdout.writeln(
      'Comprovante de saúde antigo recusado e versão anterior preservada.',
    );
    return updates;
  }
  _verify(
    state.phase == ApplicationUpdatePhase.confirmed,
    'Ativação confirmada',
  );
  return updates;
}

Future<OfficialRelease> _fixtureRelease(File file, String version) async => (
  component: UpdateComponent.mediaFlow,
  version: version,
  tag: 'v$version',
  publishedAt: DateTime.utc(2026),
  asset: 'MediaFlow-Windows-x64.zip',
  sha256: (await sha256.bind(file.openRead()).first).toString(),
  size: await file.length(),
);

final class _StaleHealth implements ProcessRunner {
  const _StaleHealth();

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async => ProcessReport(
    ProcessOutcome.exited,
    exitCode: 0,
    stdout:
        'MEDIAFLOW_HEALTH ${'0' * 48} 0.1.1 ${mediaMigrations.last.version}\n',
  );
}

Future<void> _held(
  ApplicationUpdates updates,
  Future<void> Function() action,
) async {
  final lock = await File(updates.lockPath).open(mode: FileMode.append);
  try {
    await lock.lock(FileLock.exclusive, 0, 1);
    await action();
  } finally {
    await lock.close();
  }
}

void _verify(bool condition, String where) {
  if (!condition) throw StateError(where);
}

final class _FixtureArchive implements ReleaseSource {
  const _FixtureArchive(this.file);
  final File file;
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
    await file.copy(output.path);
  }

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) => throw StateError('Fixture do aplicativo');
}
