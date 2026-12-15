import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/services/infrastructure/application_database_evolution.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

const _from = 14;
const _to = 15;
final _base = mediaMigrations.take(_from).toList(growable: false);
const _added = Migration(_to, 'application_evolution_fixture', '''
CREATE TABLE application_evolution_fixture (id INTEGER PRIMARY KEY, note TEXT);
''');

const _broken = Migration(_to, 'broken_evolution_fixture', '''
CREATE TABLE application_evolution_fixture (id INTEGER PRIMARY KEY);
INSERT INTO application_evolution_fixture VALUES (1), (1);
''');

void main() {
  group('evolução do banco com o atualizador Windows', () {
    late Directory root;
    late File profile;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('mediaflow-update-db-');
      profile = File(p.join(root.path, 'mediaflow.db'));
      MediaDatabase.open(profile, migrations: _base).close();
    });

    tearDown(() => root.delete(recursive: true));

    test(
      'snapshot inclui WAL e migra em cópia com seleção preservada',
      () async {
        final evolution = ApplicationDatabaseEvolution(
          profile.path,
          migrations: _base,
        );
        final writer = MediaDatabase.open(profile, migrations: _base);
        late final ApplicationDatabaseProof staged;
        try {
          writer.connection.select('PRAGMA wal_autocheckpoint=0');
          writer.connection.execute('INSERT INTO settings VALUES (?,?)', [
            'destination',
            r'C:\test-fixture',
          ]);
          expect(File('${profile.path}-wal').lengthSync(), greaterThan(32));
          staged = await evolution.stageSnapshot(
            sourcePath: profile.path,
            sourceSchema: _from,
            nonce: '1' * 48,
          );
          expect(_setting(profile.path), r'C:\test-fixture');
        } finally {
          writer.close();
        }

        final candidate = ApplicationDatabaseEvolution(
          profile.path,
          migrations: [..._base, _added],
        );
        final migrated = await candidate.migrateStaged(
          staged,
          targetSchema: _to,
        );
        expect(migrated.fileIdentity, staged.fileIdentity);
        expect(migrated.sha256, isNot(staged.sha256));
        expect(
          await evolution.verifyStaged(staged, expectedSchema: _to),
          migrated,
        );
        expect(
          parseApplicationDatabaseProof(applicationDatabaseProofJson(migrated)),
          migrated,
        );
        final selected = await evolution.openSelected(migrated);
        expect(_setting(selected), r'C:\test-fixture');

        await evolution.withSelected(migrated, (guarded) async {
          final client = MediaDatabase.open(
            File(guarded),
            migrations: [..._base, _added],
          );
          try {
            client.connection.execute(
              'UPDATE settings SET value=? WHERE key=?',
              [r'C:\test-fixture-updated', 'destination'],
            );
          } finally {
            client.close();
          }
          await expectLater(
            File(guarded).rename(p.join(root.path, 'while-pinned.sqlite')),
            throwsA(isA<FileSystemException>()),
          );
        });
        expect(await evolution.openSelected(migrated), selected);
        expect(_setting(selected), r'C:\test-fixture-updated');
        expect(_setting(profile.path), r'C:\test-fixture');
        final fresh = await evolution.stageSnapshot(
          sourcePath: selected,
          sourceSchema: _to,
          sourceProof: migrated,
          nonce: '2' * 48,
        );
        expect(fresh.fileIdentity, isNot(migrated.fileIdentity));
        expect(
          _setting(p.join(root.path, fresh.name)),
          r'C:\test-fixture-updated',
        );
        expect(
          () => MediaDatabase.open(File(selected), migrations: _base).close(),
          throwsA(isA<DatabaseFailure>()),
        );
      },
    );

    test('falha de migração permite reatestar a cópia anterior', () async {
      final evolution = ApplicationDatabaseEvolution(
        profile.path,
        migrations: [..._base, _broken],
      );
      final staged = await evolution.stageSnapshot(
        sourcePath: profile.path,
        sourceSchema: _from,
        nonce: '3' * 48,
      );
      await expectLater(
        evolution.migrateStaged(staged, targetSchema: _to),
        throwsA(isA<UpdateFailure>()),
      );
      expect(
        await evolution.verifyStaged(staged, expectedSchema: _from),
        staged,
      );
      final original = MediaDatabase.open(profile, migrations: _base);
      try {
        expect(original.versions.schemaVersion, _from);
      } finally {
        original.close();
      }
    });

    test(
      'preserva temporário desconhecido e recusa arquivo físico trocado',
      () async {
        final evolution = ApplicationDatabaseEvolution(
          profile.path,
          migrations: _base,
        );
        final nonce = '4' * 48;
        final unknown = File(
          p.join(root.path, 'application-db-$nonce.sqlite-wal'),
        );
        await unknown.writeAsString('sentinela');
        await expectLater(
          evolution.stageSnapshot(
            sourcePath: profile.path,
            sourceSchema: _from,
            nonce: nonce,
          ),
          throwsA(isA<UpdateFailure>()),
        );
        expect(await unknown.readAsString(), 'sentinela');
        final staged = await evolution.stageSnapshot(
          sourcePath: profile.path,
          sourceSchema: _from,
          nonce: '5' * 48,
        );
        final original = File(p.join(root.path, staged.name));
        final preserved = await original.rename(
          p.join(root.path, 'renamed.sqlite'),
        );
        await preserved.copy(original.path);
        await expectLater(
          evolution.openSelected(staged),
          throwsA(isA<UpdateFailure>()),
        );
        await expectLater(
          evolution.verifyStaged(staged, expectedSchema: _from),
          throwsA(isA<UpdateFailure>()),
        );
      },
    );
  }, skip: !Platform.isWindows);
}

String _setting(String path) {
  final connection = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return connection.select('SELECT value FROM settings').single['value']
        as String;
  } finally {
    connection.close();
  }
}
