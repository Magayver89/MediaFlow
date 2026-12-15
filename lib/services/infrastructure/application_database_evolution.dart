import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../core/windows_path.dart';
import '../../data/sqlite/media_database.dart';
import '../../data/sqlite/schema.dart';
import '../../domain/execution/execution.dart';
import '../execution/windows_publication.dart';
import 'official_releases.dart';

typedef ApplicationDatabaseProof = ({
  String name,
  String directoryIdentity,
  String fileIdentity,
  String sha256,
  int schema,
});

final _namePattern = RegExp(r'^application-db-[a-f0-9]{48}\.sqlite$');
final _noncePattern = RegExp(r'^[a-f0-9]{48}$');
final _identityPattern = RegExp(r'^file-id:[a-f0-9]{48}$');
final _digestPattern = RegExp(r'^[a-f0-9]{64}$');
const _integrity = UpdateFailure(UpdateProblem.integrity);
const _incompatible = UpdateFailure(UpdateProblem.incompatible);

Map<String, Object> applicationDatabaseProofJson(
  ApplicationDatabaseProof proof,
) => {
  'name': proof.name,
  'directoryIdentity': proof.directoryIdentity,
  'fileIdentity': proof.fileIdentity,
  'sha256': proof.sha256,
  'schema': proof.schema,
};

ApplicationDatabaseProof parseApplicationDatabaseProof(Object? value) {
  if (value
      case {
        'name': final String name,
        'directoryIdentity': final String directoryIdentity,
        'fileIdentity': final String fileIdentity,
        'sha256': final String sha256,
        'schema': final int schema,
      }
      when _namePattern.hasMatch(name) &&
          _identityPattern.hasMatch(directoryIdentity) &&
          _identityPattern.hasMatch(fileIdentity) &&
          _digestPattern.hasMatch(sha256) &&
          schema > 0 &&
          schema <= 0x7fffffff) {
    return (
      name: name,
      directoryIdentity: directoryIdentity,
      fileIdentity: fileIdentity,
      sha256: sha256,
      schema: schema,
    );
  }
  throw _integrity;
}

/// O coordenador mantém a exclusividade do perfil desde a cópia até o commit
/// da seleção. O original fica no mesmo local e nunca é substituído pela cópia.
final class ApplicationDatabaseEvolution {
  ApplicationDatabaseEvolution(
    String profileDatabase, {
    List<Migration> migrations = mediaMigrations,
  }) : _profileDatabase = WindowsPath.parse(profileDatabase, localOnly: true),
       _migrations = List.unmodifiable(migrations);

  final WindowsPath _profileDatabase;
  final List<Migration> _migrations;

  WindowsPath get _directory => WindowsPath.parse(
    p.windows.dirname(_profileDatabase.value),
    localOnly: true,
  );

  Future<ApplicationDatabaseProof> stageSnapshot({
    required String sourcePath,
    required int sourceSchema,
    required String nonce,
    ApplicationDatabaseProof? sourceProof,
    Future<void> Function(
      String name,
      String directoryIdentity,
      String fileIdentity,
    )?
    registerStaging,
  }) => _checked(() async {
    if (!_noncePattern.hasMatch(nonce)) throw _integrity;
    final source = WindowsPath.parse(sourcePath, localOnly: true);
    final sourceName = p.windows.basename(source.value);
    final sourceIsExpected = sourceProof == null
        ? source.identity == _profileDatabase.identity
        : sourceProof.schema == sourceSchema && sourceProof.name == sourceName;
    if (!sourceIsExpected ||
        p.windows.dirname(source.identity) != _directory.identity) {
      throw _integrity;
    }
    if (sourceProof != null) _validateProof(sourceProof);
    final name = 'application-db-$nonce.sqlite';
    final knownMigrations = _migrations;
    return withPinnedUpdateDirectory(_directory, (directory) async {
      final directoryIdentity = directory.physicalKey;
      return directory.withDatabaseFile(sourceName, (
        source,
        sourceIdentity,
      ) async {
        if (sourceProof != null &&
            (sourceProof.directoryIdentity != directoryIdentity ||
                sourceProof.fileIdentity != sourceIdentity)) {
          throw _integrity;
        }
        final target = directory.file(name);
        _requireNoSidecars(target.value);
        final targetIdentity = await writeNewLocalFile(
          target,
          const Stream<List<int>>.empty(),
          register: registerStaging == null
              ? null
              : (identity) =>
                    registerStaging(name, directoryIdentity, identity),
        );
        await directory.withDatabaseFile(name, (target, identity) async {
          if (identity != targetIdentity || identity == sourceIdentity) {
            throw _integrity;
          }
          await _backup(
            source.value,
            target.value,
            sourceSchema,
            knownMigrations,
          );
        });
        return _attest(
          directory,
          name,
          targetIdentity,
          sourceSchema,
          knownMigrations,
        );
      });
    });
  });

  /// O coordenador reatesta os bytes que ficaram no staging após o processo
  /// migrador. O arquivo precisa ser o mesmo criado para esta tentativa.
  Future<ApplicationDatabaseProof> verifyStaged(
    ApplicationDatabaseProof proof, {
    required int expectedSchema,
  }) => _checked(() async {
    _validateProof(proof);
    if (expectedSchema < proof.schema) throw _incompatible;
    return withPinnedUpdateDirectory(_directory, (directory) async {
      _checkDirectory(directory, proof);
      final observed = await _attest(
        directory,
        proof.name,
        proof.fileIdentity,
        expectedSchema,
        _migrations,
      );
      if (expectedSchema == proof.schema && observed.sha256 != proof.sha256) {
        throw _integrity;
      }
      return observed;
    });
  });

  /// Somente pelo processo autorizado da candidata, sobre o banco preparado.
  /// As migrações da candidata são as mesmas usadas por suas conexões normais.
  Future<ApplicationDatabaseProof> migrateStaged(
    ApplicationDatabaseProof proof, {
    required int targetSchema,
  }) => _checked(() async {
    _validateProof(proof);
    final migrations = _migrations;
    if (targetSchema <= proof.schema ||
        targetSchema != migrations.last.version) {
      throw _incompatible;
    }
    return withPinnedUpdateDirectory(_directory, (directory) async {
      _checkDirectory(directory, proof);
      await directory.withDatabaseFile(proof.name, (path, identity) async {
        if (identity != proof.fileIdentity) throw _integrity;
        final before = await _attest(
          directory,
          proof.name,
          identity,
          proof.schema,
          migrations,
        );
        if (before.sha256 != proof.sha256) throw _integrity;
        await _migrate(path.value, migrations);
      });
      return _attest(
        directory,
        proof.name,
        proof.fileIdentity,
        targetSchema,
        migrations,
      );
    });
  });

  /// Após a ativação, gravações legítimas podem modificar os bytes. A seleção
  /// continua vinculada às identidades físicas e ao esquema, com WAL visível.
  Future<String> openSelected(ApplicationDatabaseProof proof) =>
      withSelected(proof, (path) async => path);

  Future<T> withSelected<T>(
    ApplicationDatabaseProof proof,
    Future<T> Function(String path) action,
  ) => _checked(() async {
    _validateProof(proof);
    return withPinnedUpdateDirectory(_directory, (directory) async {
      _checkDirectory(directory, proof);
      return directory.withDatabaseFile(proof.name, (path, identity) async {
        if (identity != proof.fileIdentity) throw _integrity;
        _rejectNonFiles(path.value);
        await _inspect(path.value, proof.schema, _migrations);
        return action(path.value);
      });
    });
  });
}

void _validateProof(ApplicationDatabaseProof proof) {
  parseApplicationDatabaseProof(applicationDatabaseProofJson(proof));
}

void _checkDirectory(
  UpdateDirectory directory,
  ApplicationDatabaseProof proof,
) {
  if (directory.physicalKey != proof.directoryIdentity) throw _integrity;
}

Future<ApplicationDatabaseProof> _attest(
  UpdateDirectory directory,
  String name,
  String identity,
  int schema,
  List<Migration> known,
) => directory.withFile(name, (stamp) async {
  if (stamp.physicalKey != identity) throw _integrity;
  final path = directory.file(name).value;
  _requireNoSidecars(path);
  await _inspect(path, schema, known);
  return (
    name: name,
    directoryIdentity: directory.physicalKey,
    fileIdentity: identity,
    sha256: stamp.sha256,
    schema: schema,
  );
});

Iterable<String> _sidecars(String path) =>
    ['-wal', '-shm', '-journal'].map((suffix) => '$path$suffix');

void _requireNoSidecars(String path) {
  for (final companion in _sidecars(path)) {
    if (FileSystemEntity.typeSync(companion, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw _integrity;
    }
  }
}

void _rejectNonFiles(String path) {
  for (final companion in _sidecars(path)) {
    final type = FileSystemEntity.typeSync(companion, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw _integrity;
    }
  }
}

Future<void> _backup(
  String source,
  String target,
  int schema,
  List<Migration> known,
) => Isolate.run(() async {
  _rejectNonFiles(source);
  _requireNoSidecars(target);
  final original = sqlite3.open(source, mode: OpenMode.readOnly);
  try {
    original.execute('PRAGMA busy_timeout=3000');
    final before = _pragma(original, 'data_version');
    original.execute('BEGIN');
    _verify(original, schema, known);
    final copy = sqlite3.open(target, mode: OpenMode.readWrite);
    try {
      copy.execute('PRAGMA synchronous=FULL');
      await original.backup(copy, nPage: -1).drain<void>();
      // O snapshot é autônomo. Nenhum WAL da origem é copiado pelo sistema de arquivos.
      _standalone(copy);
      _verify(copy, schema, known);
    } finally {
      copy.close();
    }
    original.execute('COMMIT');
    if (_pragma(original, 'data_version') != before) throw _integrity;
  } finally {
    original.close();
  }
});

Future<void> _migrate(String path, List<Migration> migrations) =>
    Isolate.run(() {
      _requireNoSidecars(path);
      final database = MediaDatabase.open(File(path), migrations: migrations);
      try {
        _verify(database.connection, migrations.last.version, migrations);
      } finally {
        database.close();
      }
      final standalone = sqlite3.open(path, mode: OpenMode.readWrite);
      try {
        _standalone(standalone);
      } finally {
        standalone.close();
      }
    });

Future<void> _inspect(String path, int schema, List<Migration> known) =>
    Isolate.run(() {
      final database = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        database.execute('BEGIN');
        _verify(database, schema, known);
      } finally {
        database.close();
      }
    });

int _pragma(Database database, String name) =>
    database.select('PRAGMA $name').single.values.single as int;

void _standalone(Database database) {
  if (database.select('PRAGMA journal_mode=DELETE').single.values.single !=
      'delete') {
    throw _integrity;
  }
}

void _verify(Database database, int schema, List<Migration> known) {
  if (_pragma(database, 'user_version') != schema ||
      _pragma(database, 'application_id') != 0x4d464c57 ||
      database.select('PRAGMA integrity_check').singleOrNull?.values.single !=
          'ok' ||
      database.select('PRAGMA foreign_key_check').isNotEmpty) {
    throw _incompatible;
  }
  final history = database.select(
    'SELECT version,name FROM schema_migrations ORDER BY version',
  );
  if (history.length != schema) throw _incompatible;
  for (final (index, row) in history.indexed) {
    final name = row['name'];
    if (row['version'] != index + 1 ||
        name is! String ||
        name.isEmpty ||
        (index < known.length && name != known[index].name)) {
      throw _incompatible;
    }
  }
}

Future<T> _checked<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on DatabaseFailure {
    throw _incompatible;
  } on SqliteException {
    throw _incompatible;
  } on ExecutionFailure {
    throw _integrity;
  } on FileSystemException {
    throw _integrity;
  } on FormatException {
    throw _integrity;
  }
}
