// Executável de laboratório. As migrações adicionais existem só na fixture.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

const _sourceVersion = 14;
const _nextVersion = 15;
final _baseMigrations = mediaMigrations
    .take(_sourceVersion)
    .toList(growable: false);
const _candidateMigration = Migration(
  _nextVersion,
  'p06_r2_synthetic_edition',
  '''
CREATE TABLE lab_edition(
  id INTEGER PRIMARY KEY,
  value TEXT NOT NULL
) STRICT;
INSERT INTO lab_edition VALUES (1, 'confirmed-before-selection');
''',
);
const _brokenMigration = Migration(_nextVersion, 'p06_r2_synthetic_edition', '''
CREATE TABLE lab_edition(id INTEGER PRIMARY KEY);
INSERT INTO lab_edition VALUES (1), (1);
''');

const _before = r'C:\mediaflow-r2-fixture-wal';
const _after = r'C:\mediaflow-r2-fixture-after';
const _workerMarker = 'P06_R2_MIGRATION_TRANSACTION_OPEN';

typedef _Proof = ({String sha256, String identitySha256, int bytes});

Future<void> main(List<String> arguments) async {
  if (!Platform.isWindows) throw StateError('Laboratório Windows obrigatório.');
  if (arguments.length == 2 && arguments.first == '--interrupt-migration') {
    await _migrationWorker(arguments.last);
  }
  if (arguments.isNotEmpty) throw ArgumentError('Uso sem parâmetros.');

  final root = await Directory.systemTemp.createTemp('mediaflow-p06-r2-db-');
  final exclusive = await File(
    p.join(root.path, 'execution.lock'),
  ).open(mode: FileMode.append);
  try {
    await exclusive.lock(FileLock.exclusive, 0, 3);
    final evidence = await _runLaboratory(root);
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(evidence));
  } finally {
    await exclusive.close();
    // O diretório pertence exclusivamente a esta execução de laboratório.
    await root.delete(recursive: true);
  }
}

Future<Map<String, Object?>> _runLaboratory(Directory root) async {
  File fixture(String name) => File(p.join(root.path, name));
  final original = fixture('original.db');
  final backup = fixture('offline-backup.db');
  late final String walHash;
  final current = MediaDatabase.open(original, migrations: _baseMigrations);
  try {
    _require(current.versions.schemaVersion == _sourceVersion, 'Esquema base');
    current.connection.execute('PRAGMA wal_autocheckpoint=0');
    current.connection.select('PRAGMA wal_checkpoint(TRUNCATE)');
    final wal = File('${original.path}-wal');
    _require(await wal.length() == 0, 'WAL limpo antes da gravação');
    current.connection.execute('INSERT INTO settings VALUES (?,?)', [
      'destination',
      _before,
    ]);
    _require(await wal.length() > 32, 'Dados comprometidos no WAL da origem');
    walHash = (await sha256.bind(wal.openRead()).first).toString();
    await _backup(current.connection, backup);
  } finally {
    current.close();
  }
  _inspect(original, expectedVersion: _sourceVersion, destination: _before);
  _inspect(backup, expectedVersion: _sourceVersion, destination: _before);
  final originalProof = await _proof(original);
  final backupProof = await _proof(backup);
  _require(
    originalProof.identitySha256 != backupProof.identitySha256,
    'Cópia com identidade física própria',
  );

  final rejected = fixture('incomplete.db');
  final data = await backup.openRead(0, 128).first;
  await rejected.writeAsBytes(data, flush: true);
  var refusedInvalidBackup = false;
  try {
    _inspect(rejected, expectedVersion: _sourceVersion, destination: _before);
  } on SqliteException {
    refusedInvalidBackup = true;
  }
  _require(refusedInvalidBackup, 'Backup truncado recusado pelo SQLite');

  final failed = fixture('failed.db');
  await _clone(backup, failed, backupProof);
  final failedBefore = await _proof(failed);
  var rejectedFailure = false;
  try {
    MediaDatabase.open(
      failed,
      migrations: [..._baseMigrations, _brokenMigration],
    ).close();
  } on DatabaseFailure {
    rejectedFailure = true;
  }
  _require(rejectedFailure, 'Falha de migração propagada');
  _inspect(failed, expectedVersion: _sourceVersion, destination: _before);
  final failedAfter = await _proof(failed);
  _require(failedAfter == failedBefore, 'Transação falha preservou os bytes');

  final journalFile = fixture('fixture-selection.db');
  final journal = sqlite3.open(journalFile.path);
  final interrupted = fixture('interrupted.db');
  final candidate = fixture('candidate.db');
  late final Map<String, Object?> interruption;
  late final _Proof activatedProof;
  late final _Proof writtenProof;
  try {
    journal.execute('''
PRAGMA synchronous=FULL;
CREATE TABLE selection (
  id INTEGER PRIMARY KEY CHECK (id=1),
  active_bundle TEXT NOT NULL,
  active_database TEXT NOT NULL,
  phase TEXT NOT NULL
) STRICT;
INSERT INTO selection VALUES (1,'old-bundle','original','migrating');
''');
    await _clone(backup, interrupted, backupProof);
    final started = await _proof(interrupted);
    final workerExit = await _interrupt(interrupted);
    final reopened = sqlite3.open(journalFile.path, mode: OpenMode.readOnly);
    try {
      _require(
        reopened.select('SELECT * FROM selection').single['active_database'] ==
            'original',
        'Reabertura do diário preservou a seleção',
      );
    } finally {
      reopened.close();
    }
    _inspect(
      interrupted,
      expectedVersion: _sourceVersion,
      destination: _before,
    );
    final recovered = await _proof(interrupted);
    _require(
      recovered == started,
      'Interrupção preservou a cópia pré-migração',
    );
    interruption = {
      'checkpoint': 'G',
      'interruptedProcess': 'SQLite migration worker',
      'processExitCode': workerExit,
      'interruptedAfter':
          'DDL, migration ledger and user_version before COMMIT',
      'journalBeforeAndAfter': 'migrating with original database selected',
      'activeBundle': 'old-bundle',
      'activeDatabase': 'original',
      'previousBundle': null,
      'originalSchema': _sourceVersion,
      'stagingSchemaAfterRecovery': _sourceVersion,
      'stagingDatabaseBefore': _proofJson(started),
      'stagingDatabaseAfter': _proofJson(recovered),
      'preservedFiles': ['original.db', 'offline-backup.db', 'interrupted.db'],
      'integrityCheck': 'ok',
      'foreignKeyViolations': 0,
      'result': 'PASS',
      'scope': 'real Windows process and SQLite with synthetic schema only',
    };

    await _clone(backup, candidate, backupProof);
    _inspect(candidate, expectedVersion: _sourceVersion, destination: _before);
    MediaDatabase.open(
      candidate,
      migrations: [..._baseMigrations, _candidateMigration],
    ).close();
    _inspect(candidate, expectedVersion: _nextVersion, destination: _before);
    activatedProof = await _proof(candidate);
    _require(
      activatedProof.sha256 != backupProof.sha256,
      'Migração altera a cópia',
    );
    _require(await _proof(original) == originalProof, 'Origem segue atestada');
    _require(await _proof(backup) == backupProof, 'Backup segue atestado');
    _select(journal, 'migrating', 'new-bundle', 'candidate');

    final live = MediaDatabase.open(
      candidate,
      migrations: [..._baseMigrations, _candidateMigration],
    );
    try {
      live.connection.execute('UPDATE settings SET value=? WHERE key=?', [
        _after,
        'destination',
      ]);
    } finally {
      live.close();
    }
    writtenProof = await _proof(candidate);
    _require(
      writtenProof.identitySha256 == activatedProof.identitySha256 &&
          writtenProof.sha256 != activatedProof.sha256,
      'Dados legítimos posteriores',
    );

    var blockedOldVersion = false;
    try {
      MediaDatabase.open(candidate, migrations: _baseMigrations).close();
    } on DatabaseFailure catch (error) {
      blockedOldVersion = error.problem == DatabaseProblem.incompatible;
    }
    _require(blockedOldVersion, 'Versão anterior não abre esquema novo');
    _require(
      await _proof(candidate) == writtenProof,
      'Recusa preserva dados posteriores',
    );
    final selected = journal.select('SELECT * FROM selection').single;
    _require(
      selected['active_database'] == 'candidate' &&
          selected['active_bundle'] == 'new-bundle',
      'Recusa preserva a seleção',
    );

    _inspect(candidate, expectedVersion: _nextVersion, destination: _after);
    _select(journal, 'confirmed', 'compatible-previous-bundle', 'candidate');
    _inspect(candidate, expectedVersion: _nextVersion, destination: _after);
    _require(
      await _proof(candidate) == writtenProof,
      'Rollback compatível preserva as gravações',
    );
  } finally {
    journal.close();
  }

  return {
    'laboratory': 'P06-R2 SQLite migration',
    'productionSchemaChanged': false,
    'sourceBeforeAndAfter': _proofJson(originalProof),
    'committedWalSha256': walHash,
    'consistentBackup': _proofJson(backupProof),
    'validatedCandidate': _proofJson(activatedProof),
    'currentDatabaseAfterUserWriteAndRollback': _proofJson(writtenProof),
    'checks': {
      'backupIncludesCommittedWal': 'PASS',
      'invalidBackupRejected': 'PASS',
      'failedMigrationWithoutChanges': 'PASS',
      'compatibleMigrationOnIsolatedCopy': 'PASS',
      'incompatibleBinaryRollbackRejected': 'PASS',
      'compatibleBinaryRollbackPreservesNewWrites': 'PASS',
    },
    'interruption': interruption,
    'productionEvolutionApproved': false,
  };
}

void _select(Database journal, String before, String bundle, String database) {
  journal.execute('BEGIN IMMEDIATE');
  try {
    journal.execute(
      '''
UPDATE selection SET phase='confirmed', active_bundle=?, active_database=?
WHERE id=1 AND phase=?
''',
      [bundle, database, before],
    );
    _require(journal.updatedRows == 1, 'Troca atômica da seleção');
    journal.execute('COMMIT');
  } catch (_) {
    if (!journal.autocommit) journal.execute('ROLLBACK');
    rethrow;
  }
}

Future<void> _backup(Database source, File target) async {
  await target.create(exclusive: true);
  final destination = sqlite3.open(target.path);
  try {
    await source.backup(destination, nPage: -1).drain<void>();
  } finally {
    destination.close();
  }
}

Future<void> _clone(File source, File target, _Proof expected) async {
  _require(await _proof(source) == expected, 'Cópia-base íntegra');
  final database = sqlite3.open(source.path, mode: OpenMode.readOnly);
  try {
    await _backup(database, target);
  } finally {
    database.close();
  }
  _require(await _proof(source) == expected, 'Cópia-base preservada');
}

void _inspect(
  File file, {
  required int expectedVersion,
  required String destination,
}) {
  final database = sqlite3.open(file.path, mode: OpenMode.readOnly);
  try {
    final ledger = database.select(
      'SELECT version,name FROM schema_migrations ORDER BY version',
    );
    final expected = [
      ..._baseMigrations,
      _candidateMigration,
    ].take(expectedVersion);
    _require(
      ledger.length == expectedVersion &&
          expected.indexed.every((item) {
            final (index, migration) = item;
            return ledger[index]['version'] == migration.version &&
                ledger[index]['name'] == migration.name;
          }),
      'Histórico de migrações íntegro',
    );
    _require(
      database.select('PRAGMA user_version').single.values.single ==
          expectedVersion,
      'Versão do esquema verificada',
    );
    _require(
      database.select('PRAGMA application_id').single.values.single ==
          0x4d464c57,
      'Identidade da aplicação',
    );
    _require(
      database.select('PRAGMA integrity_check').single.values.single == 'ok' &&
          database.select('PRAGMA foreign_key_check').isEmpty,
      'Integridade e chaves estrangeiras',
    );
    _require(
      database.select('SELECT value FROM settings WHERE key=?', [
            'destination',
          ]).single['value'] ==
          destination,
      'Configuração legítima preservada',
    );
    _require(
      database
              .select("SELECT name FROM sqlite_schema WHERE name='lab_edition'")
              .isNotEmpty ==
          (expectedVersion == _nextVersion),
      'DDL visível somente após confirmação',
    );
  } finally {
    database.close();
  }
}

Future<_Proof> _proof(File file) async => withPinnedUpdateDirectory(
  WindowsPath.parse(file.parent.path, localOnly: true),
  (folder) => folder.withFile(
    p.basename(file.path),
    (stamp) async => (
      sha256: stamp.sha256,
      identitySha256: sha256.convert(utf8.encode(stamp.physicalKey)).toString(),
      bytes: stamp.bytes,
    ),
  ),
);

Map<String, Object> _proofJson(_Proof proof) => {
  'sha256': proof.sha256,
  'ntfsIdentitySha256': proof.identitySha256,
  'bytes': proof.bytes,
};

Future<int> _interrupt(File fixture) async {
  final childExecutable = Platform.resolvedExecutable;
  final arguments = [
    if (RegExp(
      r'^dart(vm)?\.exe$',
      caseSensitive: false,
    ).hasMatch(p.basename(childExecutable))) ...[
      '--packages=.dart_tool/package_config.json',
      Platform.script.toFilePath(),
    ],
    '--interrupt-migration',
    fixture.path,
  ];
  final child = await Process.start(
    childExecutable,
    arguments,
    runInShell: false,
  );
  final discardErrors = child.stderr.drain<void>();
  try {
    final marker = await child.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 15));
    _require(
      marker == _workerMarker,
      'Trabalhador executa a migração antes do encerramento',
    );
    _require(child.kill(), 'Interrupção real do trabalhador');
    final code = await child.exitCode.timeout(const Duration(seconds: 10));
    _require(code != 0, 'Processo encerrou sem confirmar');
    return code;
  } finally {
    child.kill();
    await discardErrors.timeout(const Duration(seconds: 10));
  }
}

Future<Never> _migrationWorker(String path) async {
  final root = p.dirname(path);
  _require(
    p.basename(path) == 'interrupted.db' &&
        p.basename(root).startsWith('mediaflow-p06-r2-db-') &&
        p.isWithin(Directory.systemTemp.path, root),
    'Perfil sintético isolado',
  );
  final db = sqlite3.open(path);
  db.execute('BEGIN IMMEDIATE');
  db.execute(_candidateMigration.sql);
  db.execute('INSERT INTO schema_migrations VALUES (?,?,?)', [
    _nextVersion,
    _candidateMigration.name,
    0,
  ]);
  db.execute('PRAGMA user_version=$_nextVersion');
  stdout.writeln(_workerMarker);
  await stdout.flush();
  // O processo pai interrompe o trabalhador antes do COMMIT.
  sleep(const Duration(seconds: 35));
  exit(6);
}

void _require(bool condition, String stage) {
  if (!condition) throw StateError(stage);
}
