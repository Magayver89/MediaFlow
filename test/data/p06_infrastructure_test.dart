import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_access_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/data/sqlite/sqlite_technical_log.dart';
import 'package:mediaflow/domain/infrastructure/access_configuration.dart';
import 'package:mediaflow/domain/infrastructure/technical_log.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/services/infrastructure/audited_process_runner.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/infrastructure/update_zip.dart';
import 'package:mediaflow/services/infrastructure/windows_reference_vault.dart';
import 'package:mediaflow/services/infrastructure/youtube_access.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

const _marker = 'MARCADOR_SINTETICO_P06_SEM_CREDENCIAL';
const _cookie =
    '# Netscape HTTP Cookie File\n.youtube.com\tTRUE\t/\tTRUE\t0\tfixture\t$_marker\n';

final class _Runner implements ProcessRunner {
  _Runner(this.invoke);
  final Future<ProcessReport> Function(ProcessRequest) invoke;
  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) => invoke(request);
}

void main() {
  late Directory temp;
  late File database;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mediaflow-p06-unit-');
    database = File(p.join(temp.path, 'isolated.db'));
  });
  tearDown(() => temp.delete(recursive: true));

  test(
    'migra v12 preenchida e preserva revisão dos lotes até autorização explícita',
    () async {
      final old = MediaDatabase.open(
        database,
        migrations: mediaMigrations.take(12).toList(),
      );
      old.connection.execute(
        "INSERT INTO authorized_batches(id,authorized_at,keep_original,conversion_preferences,state) VALUES(1,10,0,'{}','paused')",
      );
      old.close();
      final access = SqliteAccessRepository(database.path);
      expect((await access.load(batch: 1)).mode, AccessMode.anonymous);
      await access.save(AccessMode.cookieFile, Uint8List.fromList([1, 2, 3]));
      await expectLater(access.load(batch: 1), throwsA(isA<AccessFailure>()));
      await expectLater(
        access.reauthorizeBatch(1, 0),
        throwsA(isA<AccessFailure>()),
      );
      await access.reauthorizeBatch(1, 1);
      expect((await access.load(batch: 1)).mode, AccessMode.cookieFile);
      final db = MediaDatabase.open(database);
      try {
        expect(
          db.connection.select('PRAGMA integrity_check').single.values.single,
          'ok',
        );
        expect(db.connection.select('PRAGMA foreign_key_check'), isEmpty);
        expect(db.versions.schemaVersion, mediaMigrations.last.version);
        expect(
          db.connection
              .select('SELECT authorized_at FROM authorized_batches')
              .single['authorized_at'],
          10,
        );
      } finally {
        db.close();
      }
    },
  );

  test('falha na migração 13 preserva o esquema anterior', () {
    final versions = mediaMigrations.take(12).toList();
    MediaDatabase.open(database, migrations: versions).close();
    expect(
      () => MediaDatabase.open(
        database,
        migrations: [
          ...versions,
          const Migration(
            13,
            'broken_fixture',
            'CREATE TABLE fixture(id); SELECT * FROM nonexistent;',
          ),
        ],
      ),
      throwsA(isA<DatabaseFailure>()),
    );
    final db = MediaDatabase.open(database, migrations: versions);
    try {
      expect(db.versions.schemaVersion, 12);
      expect(
        db.connection.select(
          "SELECT * FROM sqlite_schema WHERE name='fixture'",
        ),
        isEmpty,
      );
    } finally {
      db.close();
    }
  });

  test(
    'usa referência DPAPI e cópia efêmera sem modificar o arquivo autorizado',
    () async {
      final file = File(p.join(temp.path, 'synthetic.txt'));
      await file.writeAsString(_cookie);
      final repo = SqliteAccessRepository(database.path);
      final access = YoutubeAccess(
        repo,
        const WindowsReferenceVault(),
        null,
        privateRoot: WindowsPath.parse(
          p.join(temp.path, 'access-staging'),
          localOnly: true,
        ),
      );
      expect((await access.session()).authenticated, isFalse);
      await access.save(AccessMode.cookieFile, file.path);
      final sealed = (await repo.load()).sealedReference!;
      expect(
        utf8.decode(sealed, allowMalformed: true),
        isNot(contains('synthetic.txt')),
      );
      expect(
        utf8.decode(sealed, allowMalformed: true),
        isNot(contains(_marker)),
      );
      final session = await access.session();
      late File temporary;
      final request = ProcessRequest(
        executable: WindowsPath.parse(r'C:\engines\yt-dlp.exe'),
        arguments: ['--ignore-config', '--simulate'],
        workingDirectory: WindowsPath.parse(r'C:\engines'),
      );
      await session.run(
        _Runner((request) async {
          expect(request.arguments, contains('--no-cookies-from-browser'));
          final flag = request.arguments.indexOf('--cookies');
          temporary = File(request.arguments[flag + 1]);
          expect(temporary.path, isNot(file.path));
          expect(await temporary.readAsString(), contains(_marker));
          await temporary.writeAsString('modificação sintética do motor');
          return const ProcessReport(ProcessOutcome.exited, exitCode: 0);
        }),
        request,
      );
      expect(await file.readAsString(), _cookie);
      expect(await temporary.exists(), isFalse);
      await file.writeAsString('$_cookie\n# trocado');
      await expectLater(session.verify(), throwsA(isA<AccessFailure>()));
      await access.save(AccessMode.anonymous, null);
      expect((await repo.load()).sealedReference, isNull);
      await expectLater(session.verify(), throwsA(isA<AccessFailure>()));
    },
    skip: !Platform.isWindows,
  );

  test('valida jar e ignora entradas de domínio não autorizado', () {
    expect(
      cookieJarForYouTube(
        utf8.encode(
          '$_cookie.example.test\tTRUE\t/\tTRUE\t0\textra\tSEGUNDO_MARCADOR\n',
        ),
      ),
      isNot(contains('SEGUNDO_MARCADOR')),
    );
    expect(
      () => cookieJarForYouTube(utf8.encode('formato inválido')),
      throwsA(isA<AccessFailure>()),
    );
  });

  test(
    'classifica expiração, CAPTCHA, acesso recusado e prazo do provedor',
    () {
      expect(
        classifyDiagnostic('ERROR: session has expired', QueryKind.video, 1),
        QueryProblem.sessionExpired,
      );
      expect(
        classifyDiagnostic('ERROR: CAPTCHA required', QueryKind.video, 1),
        QueryProblem.captcha,
      );
      expect(
        classifyDiagnostic(
          'ERROR: HTTP Error 403: Forbidden',
          QueryKind.video,
          1,
        ),
        QueryProblem.accessDenied,
      );
      expect(
        classifyDiagnostic('ERROR: 429\nRetry-After: 120', QueryKind.video, 1),
        QueryProblem.providerLimit,
      );
    },
  );

  test(
    'logs não persistem comandos, caminhos, stdout ou exceções externas',
    () async {
      final logs = SqliteTechnicalLog(database.path);
      final audited = AuditedProcessRunner(
        _Runner(
          (_) async => const ProcessReport(
            ProcessOutcome.exited,
            exitCode: 1,
            stdout: _marker,
            stderr: 'Authorization: $_marker',
          ),
        ),
        logs,
        SqliteManagedUpdates(database.path),
      );
      await audited.run(
        ProcessRequest(
          executable: WindowsPath.parse('C:\\$_marker\\yt-dlp.exe'),
          arguments: ['--cookies', 'C:\\$_marker.txt'],
          workingDirectory: WindowsPath.parse('C:\\$_marker'),
        ),
      );
      final entries = await logs.page(level: LogLevel.warn, search: 'yt-dlp');
      expect(entries, hasLength(1));
      expect(renderTechnicalLog(entries.single), isNot(contains(_marker)));
      expect(await logs.page(search: _marker), isEmpty);
      await logs.clear();
      expect(await logs.page(), isEmpty);
      expect(
        (await SqliteAccessRepository(database.path).load()).mode,
        AccessMode.anonymous,
      );
    },
    skip: !Platform.isWindows,
  );

  test('catalogo exige versão estável, URL fixada, tamanho e SHA-256', () {
    const component = UpdateComponent.deno;
    const prefix =
        'https://github.com/denoland/deno/releases/download/v2.12.0/';
    final data = <String, dynamic>{
      'draft': false,
      'prerelease': false,
      'tag_name': 'v2.12.0',
      'published_at': '2026-12-14T12:00:00Z',
      'assets': [
        {
          'name': 'deno-x86_64-pc-windows-msvc.zip',
          'state': 'uploaded',
          'size': 10,
          'digest': 'sha256:${'a' * 64}',
          'browser_download_url': '${prefix}deno-x86_64-pc-windows-msvc.zip',
        },
      ],
    };
    expect(parseOfficialRelease(component, data)?.version, '2.12.0');
    expect(compareStableVersions('2.12.0', '2.9.0'), 1);
    expect(
      parseOfficialRelease(component, {...data, 'prerelease': true}),
      isNull,
    );
    final asset = (data['assets'] as List).single as Map<String, dynamic>;
    asset['digest'] = 'sha256:invalid';
    expect(
      () => parseOfficialRelease(component, data),
      throwsA(isA<UpdateFailure>()),
    );
    asset['browser_download_url'] = 'https://official.example/fixture';
    expect(parseOfficialRelease(component, data), isNull);
  });

  test(
    'intenção interrompida preserva conjunto ativo e rollback muda a seleção atomicamente',
    () async {
      final store = SqliteManagedUpdates(database.path);
      const component = UpdateComponent.ffmpeg;
      OfficialRelease release(String version) => (
        component: component,
        version: version,
        tag: version,
        publishedAt: DateTime.utc(2026),
        asset: 'fixture.zip',
        sha256: 'a' * 64,
        size: 10,
      );
      final initial = await store.selection(component);
      await store.activate(
        component,
        await store.stage(release('8.0'), 'fixture'),
        'bundle-a',
        initial,
      );
      final first = await store.selection(component);
      await store.stage(release('8.1'), 'fixture');
      await store.finishInterrupted();
      expect(await store.selection(component), first);
      await store.activate(
        component,
        await store.stage(release('9.0'), 'fixture'),
        'bundle-b',
        first,
      );
      final updated = await store.selection(component);
      expect(updated, (active: 'bundle-b', previous: 'bundle-a'));
      await store.rollback(component, '8.0', updated);
      expect(await store.selection(component), (
        active: 'bundle-a',
        previous: 'bundle-b',
      ));
    },
  );

  test(
    'ZIP controlado extrai só o executável indicado e recusa caminhos fora do staging',
    () async {
      final zip = File(p.join(temp.path, 'fixture.zip'));
      final out = File(p.join(temp.path, 'out.exe'));
      await zip.writeAsBytes(_zip('deno.exe'));
      await extractUpdateZip(zip.path, {'deno.exe': out.path}, const {});
      expect(await out.readAsString(), 'fixture');
      await zip.writeAsBytes(_zip('../deno.exe'));
      await expectLater(
        extractUpdateZip(zip.path, {'../deno.exe': out.path}, const {}),
        throwsA(isA<UpdateFailure>()),
      );
    },
  );
}

List<int> _zip(String name) {
  final filename = ascii.encode(name);
  final body = ascii.encode('fixture');
  final archive = gzip.encode(body);
  final crc = ByteData.sublistView(
    Uint8List.fromList(archive),
  ).getUint32(archive.length - 8, Endian.little);
  final packed = ZLibEncoder(raw: true).convert(body);
  final local = ByteData(30)
    ..setUint32(0, 0x04034b50, Endian.little)
    ..setUint16(8, 8, Endian.little)
    ..setUint32(14, crc, Endian.little)
    ..setUint32(18, packed.length, Endian.little)
    ..setUint32(22, body.length, Endian.little)
    ..setUint16(26, filename.length, Endian.little);
  final central = ByteData(46)
    ..setUint32(0, 0x02014b50, Endian.little)
    ..setUint16(10, 8, Endian.little)
    ..setUint32(16, crc, Endian.little)
    ..setUint32(20, packed.length, Endian.little)
    ..setUint32(24, body.length, Endian.little)
    ..setUint16(28, filename.length, Endian.little);
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, 1, Endian.little)
    ..setUint16(10, 1, Endian.little)
    ..setUint32(12, 46 + filename.length, Endian.little)
    ..setUint32(16, 30 + filename.length + packed.length, Endian.little);
  return [
    ...local.buffer.asUint8List(),
    ...filename,
    ...packed,
    ...central.buffer.asUint8List(),
    ...filename,
    ...end.buffer.asUint8List(),
  ];
}
