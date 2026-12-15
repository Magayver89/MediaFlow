import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../domain/infrastructure/access_configuration.dart';
import 'media_database.dart';

final class SqliteAccessRepository
    implements AccessRepository, AccessStagingRepository {
  const SqliteAccessRepository(this.path);
  final String path;

  @override
  Future<void> registerStaging(AccessStaging staging) => _use(
    (db) => db.connection.execute('INSERT INTO access_staging VALUES (?,?,?)', [
      staging.folder,
      staging.folderIdentity,
      staging.fileIdentity,
    ]),
  );

  @override
  Future<List<AccessStaging>> privateStaging() => _use(
    (db) => [
      for (final row in db.connection.select(
        'SELECT folder,folder_identity,file_identity FROM access_staging',
      ))
        (
          folder: row['folder'] as String,
          folderIdentity: row['folder_identity'] as String,
          fileIdentity: row['file_identity'] as String,
        ),
    ],
  );

  @override
  Future<void> forgetStaging(AccessStaging staging) => _use(
    (db) => db.connection.execute(
      'DELETE FROM access_staging WHERE folder=? AND folder_identity=? AND file_identity=?',
      [staging.folder, staging.folderIdentity, staging.fileIdentity],
    ),
  );

  Future<T> _use<T>(T Function(MediaDatabase) work) {
    final location = path;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(location));
      try {
        return db.transaction(() => work(db));
      } finally {
        db.close();
      }
    });
  }

  @override
  Future<StoredAccess> load({int? batch}) => _use((db) {
    final row = db.connection
        .select('SELECT * FROM access_configuration WHERE id=1')
        .single;
    final revision = row['revision'] as int;
    if (batch != null &&
        db.connection.select(
              'SELECT access_revision FROM authorized_batches WHERE id=?',
              [batch],
            ).singleOrNull?['access_revision'] !=
            revision) {
      throw const AccessFailure(AccessProblem.changed);
    }
    return (
      mode: AccessMode.values.byName(row['mode'] as String),
      revision: revision,
      sealedReference: row['sealed_reference'] as Uint8List?,
    );
  });

  @override
  Future<void> save(AccessMode mode, Uint8List? sealedReference) => _use((db) {
    db.connection.execute(
      '''
      UPDATE access_configuration SET mode=?,revision=revision+1,sealed_reference=? WHERE id=1
    ''',
      [mode.name, sealedReference],
    );
  });

  @override
  Future<void> reauthorizeBatch(int batch, int testedRevision) => _use((db) {
    final connection = db.connection;
    connection.execute(
      '''
      UPDATE authorized_batches SET access_revision=? WHERE id=? AND state='paused'
        AND ?=(SELECT revision FROM access_configuration WHERE id=1)
    ''',
      [testedRevision, batch, testedRevision],
    );
    if (connection.updatedRows != 1) {
      throw const AccessFailure(AccessProblem.changed);
    }
  });
}
