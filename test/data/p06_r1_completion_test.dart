import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/data/sqlite/sqlite_technical_log.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/domain/infrastructure/technical_log.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/application_bundle.dart';
import 'package:mediaflow/services/infrastructure/application_update_journal.dart';
import 'package:mediaflow/services/infrastructure/application_updates.dart';
import 'package:mediaflow/services/infrastructure/infrastructure_diagnostics.dart';
import 'package:mediaflow/services/infrastructure/managed_bundle.dart';
import 'package:mediaflow/services/infrastructure/managed_update_recovery.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/infrastructure/sanitized_diagnostic.dart';
import 'package:path/path.dart' as p;

const _secret = 'synthetic-private-marker-654321';
const _schema = 14;

void main() {
  late Directory folder;
  late File file;
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('mediaflow-p06-r1-');
    file = File(p.join(folder.path, 'test.db'));
  });
  tearDown(() => folder.delete(recursive: true));

  test(
    'a migração 14 preserva a fila v13 e espelha eventos com campos permitidos',
    () async {
      final previous = MediaDatabase.open(
        file,
        migrations: mediaMigrations.take(13).toList(),
      );
      previous.connection.execute(
        "INSERT INTO authorized_batches(id,authorized_at,keep_original,conversion_preferences,state) VALUES(1,10,0,'{}','paused')",
      );
      previous.close();
      final db = MediaDatabase.open(file);
      expect(db.versions.schemaVersion, mediaMigrations.last.version);
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final event in [
        'started',
        'transientRetry',
        'done',
        'providerBackoff',
        _secret,
      ]) {
        db.connection.execute(
          'INSERT INTO authorized_queue_events(batch_id,event,issue,recorded_at) VALUES(1,?,?,?)',
          [event, _secret, now],
        );
      }
      db.close();
      final logs = SqliteTechnicalLog(file.path);
      final events = await logs.page();
      expect(events.map((entry) => entry.queueEvent), [
        QueueLogEvent.providerBackoff,
        QueueLogEvent.done,
        QueueLogEvent.transientRetry,
        QueueLogEvent.started,
      ]);
      expect(events.map(renderTechnicalLog).join(), isNot(contains(_secret)));
      expect(await logs.page(search: 'nova tentativa'), hasLength(1));
      await logs.clear();
      final after = MediaDatabase.open(file);
      try {
        expect(
          after.connection.select('SELECT * FROM authorized_queue_events'),
          hasLength(5),
        );
        expect(after.connection.select('PRAGMA foreign_key_check'), isEmpty);
      } finally {
        after.close();
      }
    },
  );

  test(
    'exportação consolidada elimina caminhos e versões não reconhecidas',
    () async {
      final report = InfrastructureReport(
        database: (
          path: _secret,
          sqliteVersion: _secret,
          schemaVersion: _schema,
          problem: null,
        ),
        settings: null,
        storage: null,
        engines: [
          (
            kind: EngineKind.deno,
            path: _secret,
            version: _secret,
            state: EngineState.available,
          ),
        ],
      );
      final projection = renderSanitizedDiagnostic(
        report,
        [],
        queueActive: true,
        publicationUncertain: true,
        appVersion: '0.1.0+1',
      );
      expect(projection, contains('SQLite · esquema 14'));
      expect(projection, contains('Publicação pendente'));
      expect(projection, isNot(contains(_secret)));
      if (Platform.isWindows) {
        final output = p.join(folder.path, 'sanitized.txt');
        await writeSanitizedDiagnostic(output, projection);
        expect(await File(output).readAsString(), '$projection\n');
        await expectLater(
          writeSanitizedDiagnostic(output, 'outra gravação'),
          throwsA(anything),
        );
        expect(await File(output).readAsString(), '$projection\n');
      }
    },
  );

  test('manifesto exige identidade, arquitetura e inventário completo', () {
    final valid = _manifest();
    ApplicationManifest parse(Map<String, Object?> json) =>
        ApplicationManifest.parse(utf8.encode(jsonEncode(json)));
    expect(parse(valid).schema, _schema);
    expect(
      () => parse({...valid, 'architecture': 'arm64'}),
      throwsA(isA<UpdateFailure>()),
    );
    expect(
      () => parse({...valid, 'project': 'different/project'}),
      throwsA(isA<UpdateFailure>()),
    );
    final entries = valid['files']! as List;
    for (final name in [
      '../outside.dll',
      'data\\outside.dll',
      'unapproved.exe',
      'MEDIAFLOW.EXE',
    ]) {
      expect(
        () => parse({
          ...valid,
          'files': [...entries, _member(name)],
        }),
        throwsA(isA<UpdateFailure>()),
      );
    }
    expect(
      () => parse({...valid, 'files': entries.skip(1).toList()}),
      throwsA(isA<UpdateFailure>()),
    );
  });

  test(
    'manifesto declara explicitamente os esquemas de origem compatíveis',
    () {
      ApplicationManifest parse(Map<String, Object?> json) =>
          ApplicationManifest.parse(utf8.encode(jsonEncode(json)));
      expect(parse(_manifest()).compatibleSourceSchemas, isEmpty);
      final target = {..._manifest(), 'schema': 15};
      expect(
        parse({
          ...target,
          'compatibleSourceSchemas': [13, 14],
        }).compatibleSourceSchemas,
        {13, 14},
      );
      for (final invalid in [
        null,
        '14',
        [14, 14],
        [15],
        [0],
        [16],
        [14.0],
      ]) {
        expect(
          () => parse({...target, 'compatibleSourceSchemas': invalid}),
          throwsA(isA<UpdateFailure>()),
        );
      }
    },
  );

  test(
    'diário independente e preflight preservam banco e WAL confirmados',
    () async {
      final db = MediaDatabase.open(file);
      db.connection.execute(
        "INSERT INTO settings VALUES ('destination','C:\\fixture')",
      );
      final journal = ApplicationUpdateJournal(file.path);
      await journal.change(ApplicationUpdatePhase.idle, (
        phase: ApplicationUpdatePhase.waiting,
        active: null,
        previous: null,
        candidate: null,
        rollback: false,
      ));
      expect(await journal.pending(), isTrue);
      expect(
        await applicationDatabaseSchema(file.path),
        mediaMigrations.last.version,
      );
      expect(db.connection.select('SELECT * FROM settings'), hasLength(1));
      db.close();
      final reopened = ApplicationUpdateJournal(file.path);
      expect((await reopened.read())?.phase, ApplicationUpdatePhase.waiting);
      await expectLater(
        reopened.change(ApplicationUpdatePhase.idle, (
          phase: ApplicationUpdatePhase.health,
          active: null,
          previous: null,
          candidate: null,
          rollback: false,
        )),
        throwsA(isA<UpdateFailure>()),
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'recuperação remove só o temporário registrado de uma tentativa interrompida',
    () async {
      MediaDatabase.open(file).close();
      final store = SqliteManagedUpdates(file.path);
      final root = managedRoot(file.path);
      final staged = WindowsPath.parse(p.join(root.value, 'bundle-fixture'));
      await withPinnedUpdateDirectory(
        root,
        (_) => withPinnedUpdateDirectory(staged, (dir) async {
          final attempt = await store.stage(
            (
              component: UpdateComponent.deno,
              version: '1.2.3',
              tag: 'v1.2.3',
              publishedAt: DateTime.utc(2026),
              asset: 'fixture',
              sha256: 'a' * 64,
              size: 10,
            ),
            jsonEncode({
              'directory': 'bundle-fixture',
              'identity': dir.physicalKey,
            }),
          );
          await writeNewLocalFile(
            dir.file('package.bin'),
            Stream.value([1, 2, 3]),
            register: (id) =>
                store.recordStagingFile(attempt, 'package.bin', id),
          );
          await writeNewLocalFile(
            dir.file('unregistered.txt'),
            Stream.value([4, 5, 6]),
          );
        }, create: true),
        create: true,
      );
      await recoverManagedUpdateStaging(store);
      expect(await File(p.join(staged.value, 'package.bin')).exists(), isFalse);
      expect(
        await File(p.join(staged.value, 'unregistered.txt')).readAsBytes(),
        [4, 5, 6],
      );
    },
    skip: !Platform.isWindows,
  );
}

Map<String, Object> _member(String name) => {
  'path': name,
  'bytes': 1,
  'sha256': 'a' * 64,
};
Map<String, Object?> _manifest() => {
  'format': 1,
  'project': 'Magayver89/MediaFlow',
  'version': '0.1.2',
  'architecture': 'windows-x64',
  'schema': _schema,
  'files': [
    for (final path in [
      'MediaFlow.exe',
      'MediaFlowProcessHost.exe',
      'flutter_windows.dll',
      'sqlite3.dll',
      'data/app.so',
      'data/icudtl.dat',
      'data/flutter_assets/AssetManifest.bin',
    ])
      _member(path),
  ],
};
