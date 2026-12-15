// Launch only from the script that points LOCALAPPDATA to a fresh fixture.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/application_bundle.dart';
import 'package:mediaflow/services/infrastructure/application_update_journal.dart';
import 'package:mediaflow/services/infrastructure/application_updates.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

const _checkpoints = {
  'A': ApplicationUpdateCheckpoint.intentRegistered,
  'C': ApplicationUpdateCheckpoint.packageValidated,
  'D': ApplicationUpdateCheckpoint.previousVersionPreserved,
  'E': ApplicationUpdateCheckpoint.provisionalSelection,
  'F': ApplicationUpdateCheckpoint.awaitingOperationalProof,
  'H': ApplicationUpdateCheckpoint.operationalProofReceived,
  'I': ApplicationUpdateCheckpoint.rollbackProvisional,
  'J': ApplicationUpdateCheckpoint.confirmedBeforeCleanup,
};
const _marker = 'MEDIAFLOW_P06_R2_INTERRUPT';
const _unknown = 'preservar-conteudo-sintetico';

Future<void> main(List<String> args) async {
  final worker = args.firstOrNull == '--worker';
  final inputs = worker ? args.skip(1).toList() : args;
  if (inputs.length != 5 ||
      !{..._checkpoints.keys, 'B', 'setup'}.contains(inputs.first)) {
    throw ArgumentError(
      'Informe cenário, host, ZIP, versão e executável da origem de teste',
    );
  }
  final lab = _Laboratory(inputs);
  if (worker) {
    await lab.worker();
  } else {
    await lab.verify();
  }
}

final class _Laboratory {
  _Laboratory(this.inputs)
    : profile = _isolatedProfile(),
      runner = WindowsProcessRunner(
        launcher: WindowsPath.parse(p.absolute(inputs[1]), localOnly: true),
      ),
      original = WindowsPath.parse(p.absolute(inputs[4]), localOnly: true);

  final List<String> inputs;
  final String profile;
  final WindowsProcessRunner runner;
  final WindowsPath original;
  String get scenario => inputs.first;
  File get database =>
      File(p.join(profile, 'MediaFlow', 'data', 'mediaflow.db'));
  File get archive => File(p.absolute(inputs[2]));

  static String _isolatedProfile() {
    final profile = Platform.environment['LOCALAPPDATA'];
    if (profile == null ||
        profile != Platform.environment['MEDIAFLOW_P06_R2_PROFILE'] ||
        !p.windows.isWithin(Directory.systemTemp.path, profile) ||
        !p.windows.basename(profile).startsWith('mediaflow-p06-r2-')) {
      throw StateError('O perfil precisa ser uma fixture temporária P06-R2');
    }
    return profile;
  }

  Future<void> worker() async {
    final journal = ApplicationUpdateJournal(database.path);
    final source = _FixtureRelease(archive, scenario == 'B' ? journal : null);
    final updates = ApplicationUpdates(
      database.path,
      source,
      _HealthTrace(runner),
      checkpoint: (point) async {
        stdout.writeln('CHECKPOINT ${point.name}');
        await stdout.flush();
        if (point == _checkpoints[scenario]) await _interrupt(point.name);
      },
    );
    if (scenario == 'I') {
      await _whileHeld(updates, updates.requestRollbackWhileHeld);
    } else {
      final release = (
        component: UpdateComponent.mediaFlow,
        version: inputs[3],
        tag: 'v${inputs[3]}',
        publishedAt: DateTime.utc(2026),
        asset: 'MediaFlow-Windows-x64.zip',
        sha256: await _hash(archive),
        size: await archive.length(),
      );
      await _whileHeld(
        updates,
        () => updates.prepareWhileHeld(
          release,
          '0.1.0',
          ProcessCancellation(),
          (_, _) {},
          installedExecutable: original,
        ),
      );
    }
    if (scenario == 'J') await _recoveryFixture(updates);
    final boot = await updates.boot();
    await boot.lease?.close();
    _require(
      scenario == 'setup' && boot.delegated,
      'Interrupção obrigatória foi ignorada',
    );
  }

  Future<void> verify() async {
    _require(
      !await database.exists(),
      'Laboratório exige banco temporário novo',
    );
    final db = MediaDatabase.open(database);
    try {
      db.connection.execute('INSERT INTO settings VALUES (?,?)', [
        'destination',
        r'C:\fixture-p06-r2',
      ]);
    } finally {
      db.close();
    }
    final schemaBefore = await _databaseProof(database);
    final runnerSource = _FixtureRelease(archive, null);
    final updates = ApplicationUpdates(database.path, runnerSource, runner);
    if (scenario == 'I') {
      final originalSelection = await _run('setup');
      _require(
        originalSelection.outcome == ProcessOutcome.exited &&
            originalSelection.exitCode == 0,
        'Preparação do rollback falhou',
      );
    }
    final expectedPoint = scenario == 'B'
        ? 'downloadRegistered'
        : _checkpoints[scenario]!.name;
    var output = '';
    final cancellation = ProcessCancellation();
    final interruption = await _run(
      scenario,
      cancellation: cancellation,
      onOutput: (chunk) {
        if (chunk.channel != OutputChannel.stdout || output.length >= 512) {
          return;
        }
        output += chunk.text;
        if (output.contains('$_marker $expectedPoint')) cancellation.cancel();
      },
    );
    _require(
      interruption.outcome == ProcessOutcome.cancelled &&
          output.contains('$_marker $expectedPoint'),
      'Interrupção não atingiu $expectedPoint. ${interruption.diagnostic} $output',
    );

    final before = (await updates.journal.read())!;
    final staged = await updates.journal.unfinishedStaging();
    final untouched = staged
        .map((stage) => Directory(p.join(updates.versions.value, stage.folder)))
        .where(
          (folder) => File(p.join(folder.path, 'unknown.txt')).existsSync(),
        )
        .singleOrNull;
    if (scenario == 'B' || scenario == 'J') {
      _require(
        untouched != null,
        'Temporário e arquivo desconhecido precisam ser exercitados',
      );
    }
    final beforeBundles = await _bundleProof(updates, before);

    // A Job Object termina a candidata junto do trabalhador. Aguardar somente
    // a liberação das travas do perfil de teste antes de abrir a recuperação.
    for (var attempt = 0; ; attempt++) {
      try {
        _require(
          !await updates.completePending(),
          'Recuperação iniciou uma candidata',
        );
        break;
      } on FileSystemException catch (error) {
        if (error.osError?.errorCode != 33 || attempt == 50) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    final after = (await updates.journal.read())!;
    final checked = await _databaseProof(database);
    final expected = switch (scenario) {
      'A' || 'B' || 'C' || 'D' => ApplicationUpdatePhase.recovery,
      'E' || 'F' || 'H' || 'I' => ApplicationUpdatePhase.openingFailed,
      'J' => ApplicationUpdatePhase.confirmed,
      _ => throw StateError('Cenário sem mapeamento'),
    };
    final expectedBefore = switch (scenario) {
      'A' || 'B' => ApplicationUpdatePhase.preparing,
      'C' || 'D' => ApplicationUpdatePhase.validated,
      'E' || 'F' || 'H' || 'I' => ApplicationUpdatePhase.opening,
      'J' => ApplicationUpdatePhase.confirmed,
      _ => throw StateError('Cenário sem mapeamento'),
    };
    _require(
      before.phase == expectedBefore &&
          after.phase == expected &&
          before.active == after.active &&
          before.previous == after.previous &&
          before.candidate == after.candidate,
      'A recuperação mudou prematuramente o conjunto selecionado',
    );
    _require(
      checked == schemaBefore &&
          checked.integrity &&
          checked.foreignKeyViolations == 0,
      'Banco temporário alterado pela recuperação ou com falha de integridade',
    );
    final afterBundles = await _bundleProof(updates, after);
    _require(
      jsonEncode(beforeBundles) == jsonEncode(afterBundles),
      'Pacote comprovado mudou',
    );
    _require(
      (await updates.journal.operationalState()).activation == null ||
          scenario == 'J',
      'Prova pendente deveria estar revogada',
    );

    final preserved = <String>[];
    if (untouched != null) {
      _require(
        await File(p.join(untouched.path, 'unknown.txt')).readAsString() ==
            _unknown,
        'Arquivo sem identidade conhecida foi alterado',
      );
      _require(
        !await File(p.join(untouched.path, 'download.bin')).exists(),
        'Temporário cadastrado não foi removido',
      );
      preserved.add('unknown.txt');
    }
    stdout.writeln(
      jsonEncode({
        'scenario': scenario,
        'checkpoint': expectedPoint,
        'process': 'Windows Job Object / worker do atualizador',
        'processOutcome': interruption.outcome.name,
        'before': before.phase.name,
        'after': after.phase.name,
        'bundles': afterBundles,
        'sqlite': {
          'schema': checked.schema,
          'integrity': checked.integrity,
          'foreignKeyViolations': checked.foreignKeyViolations,
          'sha256': checked.sha256,
          'identitySha256': checked.identitySha256,
        },
        'preservedFiles': preserved,
        'result': 'PASS',
        if (scenario == 'B')
          'limitation': 'fluxo sintético sem provedor, gravação NTFS real',
        if (scenario == 'C' || scenario == 'D')
          'atomicRecord': 'candidate + previous',
        if (scenario == 'F')
          'equivalent': 'janela operacional pendente, após saúde preliminar',
      }),
    );
  }

  Future<ProcessReport> _run(
    String point, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) => runner.run(
    ProcessRequest(
      executable: WindowsPath.parse(
        Platform.resolvedExecutable,
        localOnly: true,
      ),
      workingDirectory: WindowsPath.parse(
        Directory.current.path,
        localOnly: true,
      ),
      arguments: [
        '--packages=.dart_tool/package_config.json',
        Platform.script.toFilePath(),
        '--worker',
        point,
        ...inputs.skip(1),
      ],
      timeout: const Duration(minutes: 2),
    ),
    cancellation: cancellation,
    onOutput: onOutput,
  );
}

Future<void> _whileHeld(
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

Future<Map<String, Object?>> _bundleProof(
  ApplicationUpdates updates,
  ApplicationUpdateRecord state,
) async {
  final bundles = {
    'active': state.active,
    'previous': state.previous,
    'candidate': state.candidate,
  };
  final proofs = <String, Object?>{};
  for (final entry in bundles.entries) {
    final bundle = entry.value;
    proofs[entry.key] = bundle == null
        ? null
        : await withApplicationBundle(
            updates.versions,
            bundle,
            (_, manifest) async => {
              'version': manifest.version,
              'schema': manifest.schema,
              'manifestSha256': bundle.manifestSha256,
              'identitySha256': sha256
                  .convert(utf8.encode(bundle.identity))
                  .toString(),
            },
          );
  }
  return proofs;
}

typedef _DatabaseProof = ({
  int schema,
  bool integrity,
  int foreignKeyViolations,
  String sha256,
  String identitySha256,
});

Future<_DatabaseProof> _databaseProof(File database) async {
  final parent = WindowsPath.parse(database.parent.path, localOnly: true);
  final db = sqlite3.open(database.path, mode: OpenMode.readOnly);
  try {
    final stamp = await withPinnedUpdateDirectory(
      parent,
      (directory) =>
          directory.withFile(p.basename(database.path), (stamp) async => stamp),
    );
    return (
      schema: db.select('PRAGMA user_version').single.values.single as int,
      integrity:
          db.select('PRAGMA integrity_check').single.values.single == 'ok',
      foreignKeyViolations: db.select('PRAGMA foreign_key_check').length,
      sha256: stamp.sha256,
      identitySha256: sha256.convert(utf8.encode(stamp.physicalKey)).toString(),
    );
  } finally {
    db.close();
  }
}

Future<void> _recoveryFixture(ApplicationUpdates updates) async {
  const stage = 'app-recoverytest';
  final root = WindowsPath.parse(p.join(updates.versions.value, stage));
  await withPinnedUpdateDirectory(root, (folder) async {
    await updates.journal.registerStage(stage, folder.physicalKey);
    await _unknownFile(folder);
    await writeNewLocalFile(
      folder.file('download.bin'),
      Stream.value([1, 2, 3]),
      register: (identity) =>
          updates.journal.registerEntry(stage, 'download.bin', identity),
    );
  }, create: true);
}

Future<void> _unknownFile(UpdateDirectory folder) => writeNewLocalFile(
  folder.file('unknown.txt'),
  Stream.value(utf8.encode(_unknown)),
);

Future<void> _interrupt(String checkpoint) async {
  stdout.writeln('$_marker $checkpoint');
  await stdout.flush();
  await Future<void>.delayed(const Duration(minutes: 3));
}

Future<String> _hash(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

void _require(bool condition, String message) {
  if (!condition) throw StateError(message);
}

final class _FixtureRelease implements ReleaseSource {
  const _FixtureRelease(this.archive, this.interruptDownload);
  final File archive;
  final ApplicationUpdateJournal? interruptDownload;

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
    final journal = interruptDownload;
    if (journal == null) {
      await archive.copy(output.path);
      return;
    }
    final root = WindowsPath.parse(output.parent.path, localOnly: true);
    await withPinnedUpdateDirectory(root, (folder) async {
      await _unknownFile(folder);
      await writeNewLocalFile(
        folder.file('download.bin'),
        (() async* {
          yield [1, 2, 3];
          await _interrupt('downloadRegistered');
        })(),
        register: (identity) => journal.registerEntry(
          p.basename(root.value),
          'download.bin',
          identity,
        ),
      );
    });
  }

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) async => throw StateError('Fixture do pacote MediaFlow');
}

final class _HealthTrace implements ProcessRunner {
  const _HealthTrace(this.systemRunner);
  final ProcessRunner systemRunner;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    final result = await systemRunner.run(
      request,
      cancellation: cancellation,
      onOutput: onOutput,
    );
    stdout.writeln(
      'SAUDE ${result.diagnostic} comprovante=${result.stdout.contains('MEDIAFLOW_HEALTH ')}',
    );
    await stdout.flush();
    return result;
  }
}
