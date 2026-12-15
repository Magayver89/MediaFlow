import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_access_repository.dart';
import 'package:mediaflow/domain/infrastructure/access_configuration.dart';
import 'package:mediaflow/services/infrastructure/windows_reference_vault.dart';
import 'package:mediaflow/services/infrastructure/youtube_access.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

const _vault = WindowsReferenceVault();
final _changed = isA<AccessFailure>().having(
  (failure) => failure.problem,
  'problema',
  AccessProblem.changed,
);

void main() {
  group('autorização física do Firefox', () {
    late Directory temp;
    late Directory profile;
    late Directory profiles;
    late File database;
    late SqliteAccessRepository repository;
    late YoutubeAccess access;
    late ProcessRequest request;

    Future<Directory> createProfile(String location) async {
      final dir = await Directory(location).create();
      await File(p.join(dir.path, 'cookies.sqlite')).writeAsString('fixture');
      return dir;
    }

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('mediaflow-firefox-test-');
      profiles = await Directory(p.join(temp.path, 'Profiles')).create();
      profile = await createProfile(p.join(profiles.path, 'autorizado'));
      database = File(p.join(temp.path, 'isolated.db'));
      repository = SqliteAccessRepository(database.path);
      access = YoutubeAccess(
        repository,
        _vault,
        WindowsPath.parse(profiles.path),
      );
      request = ProcessRequest(
        executable: WindowsPath.parse(r'C:\fixture\yt-dlp.exe'),
        workingDirectory: WindowsPath.parse(r'C:\fixture'),
        arguments: const ['--simulate'],
      );
    });
    tearDown(() => temp.delete(recursive: true));

    test(
      'persiste o ID por DPAPI e mantém a pasta presa até o motor sair',
      () async {
        await access.save(AccessMode.firefox, profile.path);
        final stored = await repository.load();
        final encrypted = utf8.decode(
          stored.sealedReference!,
          allowMalformed: true,
        );
        expect(encrypted, isNot(contains('autorizado')));
        expect(encrypted, isNot(contains('file-id:')));
        final reopened = YoutubeAccess(
          SqliteAccessRepository(database.path),
          _vault,
          WindowsPath.parse(profiles.path),
        );
        final session = await reopened.session();
        await File(
          p.join(profile.path, 'cookies.sqlite'),
        ).writeAsString('atualização normal');
        await session.verify();
        final renamed = p.join(profiles.path, 'renomeado');
        final runner = _Runner((job) async {
          expect(job.arguments, [
            '--no-cookies',
            '--cookies-from-browser',
            'firefox:${profile.path}',
            '--simulate',
          ]);
          await expectLater(
            profile.rename(renamed),
            throwsA(isA<FileSystemException>()),
          );
        });
        await session.run(runner, request);
        expect(runner.calls, 1);
        await profile.rename(renamed);
        await expectLater(session.verify(), throwsA(_changed));
        await expectLater(session.run(runner, request), throwsA(_changed));
        expect(runner.calls, 1);
      },
    );

    test(
      'recusa substituição no mesmo caminho e preserva lote até reautorização',
      () async {
        await access.save(AccessMode.firefox, profile.path);
        final revision = (await repository.load()).revision;
        final db = MediaDatabase.open(database);
        try {
          db.connection.execute(
            '''
          INSERT INTO authorized_batches
            (id,authorized_at,keep_original,conversion_preferences,state,access_revision)
          VALUES (1,10,0,'{}','paused',?)
        ''',
            [revision],
          );
        } finally {
          db.close();
        }
        final firstSession = await access.session(batch: 1);
        // Mantém a pasta original existente para impedir reutilização do ID.
        await profile.rename(p.join(profiles.path, 'anterior'));
        await createProfile(profile.path);
        final runner = _Runner((_) async {});
        await expectLater(firstSession.run(runner, request), throwsA(_changed));
        final reopened = YoutubeAccess(
          repository,
          _vault,
          WindowsPath.parse(profiles.path),
        );
        await expectLater(
          (await reopened.session(batch: 1)).verify(),
          throwsA(_changed),
        );
        expect(runner.calls, 0);
        await reopened.save(AccessMode.firefox, profile.path);
        await expectLater(reopened.session(batch: 1), throwsA(_changed));
        final current = await reopened.session();
        await current.verify();
        await repository.reauthorizeBatch(1, current.revision);
        await (await reopened.session(batch: 1)).run(runner, request);
        expect(runner.calls, 1);
      },
    );

    test('recusa referência legada ou identidade desconhecida', () async {
      for (final identity in [null, 'inválida']) {
        await repository.save(
          AccessMode.firefox,
          _vault.protect(
            jsonEncode({'path': profile.path, 'profileIdentity': ?identity}),
          ),
        );
        await expectLater(access.session(), throwsA(_changed));
      }
    });

    test('perfil removido bloqueia verificação e despacho', () async {
      await access.save(AccessMode.firefox, profile.path);
      final session = await access.session();
      await profile.delete(recursive: true);
      final runner = _Runner((_) async {});
      await expectLater(session.run(runner, request), throwsA(_changed));
      expect(runner.calls, 0);
    });

    test('junction não é aceita como origem ou como substituição', () async {
      await access.save(AccessMode.firefox, profile.path);
      final session = await access.session();
      final moved = await profile.rename(p.join(profiles.path, 'origem'));
      final system = Platform.environment['SystemRoot']!;
      final result = await Process.run(
        p.join(
          system,
          'System32',
          'WindowsPowerShell',
          'v1.0',
          'powershell.exe',
        ),
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'$ErrorActionPreference="Stop"; New-Item -ItemType Junction -Path $env:MF_FIREFOX_LINK -Target $env:MF_FIREFOX_TARGET | Out-Null',
        ],
        environment: {
          'MF_FIREFOX_LINK': profile.path,
          'MF_FIREFOX_TARGET': moved.path,
        },
      );
      expect(result.exitCode, 0);
      final runner = _Runner((_) async {});
      final link = Link(profile.path);
      try {
        await expectLater(session.run(runner, request), throwsA(_changed));
        expect(runner.calls, 0);
        await expectLater(
          access.save(AccessMode.firefox, profile.path),
          throwsA(isA<AccessFailure>()),
        );
      } finally {
        await link.delete();
      }
    });
  }, skip: !Platform.isWindows);
}

final class _Runner implements ProcessRunner {
  _Runner(this.invoke);
  final Future<void> Function(ProcessRequest) invoke;
  var calls = 0;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    calls++;
    await invoke(request);
    return const ProcessReport(ProcessOutcome.exited, exitCode: 0);
  }
}
