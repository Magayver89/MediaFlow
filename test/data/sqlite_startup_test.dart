import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_job_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_library_repository.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';

void main() {
  late Directory temporary;
  late File file;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('mediaflow-startup-test-');
    file = File.fromUri(temporary.uri.resolve('data/mediaflow.db'));
  });
  tearDown(() => temporary.deleteSync(recursive: true));

  test(
    'primeira inicialização cria o banco e aplica a migração uma vez',
    () async {
      expect(file.existsSync(), isFalse);
      final status = await SqliteInfrastructureSettings(file.path).initialize();
      expect(status.problem, isNull);
      expect(status.schemaVersion, mediaMigrations.last.version);
      expect(file.existsSync(), isTrue);

      final db = MediaDatabase.open(file);
      addTearDown(db.close);
      expect(
        db.connection
            .select('SELECT version FROM schema_migrations ORDER BY version')
            .map((row) => row['version']),
        List.generate(mediaMigrations.length, (index) => index + 1),
      );
    },
  );

  test('reabertura mantém configurações, tema e tentativa ativa', () async {
    final appearance = FileAppearanceRepository(temporary);
    await appearance.save(AppearancePreference.dark);
    final settings = SqliteInfrastructureSettings(file.path);
    final destination = WindowsPath.parse(r'C:\MediaFlow\Destino');
    await settings.setPath(InfrastructurePath.destination, destination);

    final db = MediaDatabase.open(file);
    addTearDown(db.close);
    final jobs = SqliteJobRepository(db);
    SqliteLibraryRepository(db).saveVideo((
      id: '00123',
      title: 'Título original',
      channel: null,
      durationMs: null,
    ));
    final job = jobs.enqueue(
      videoId: '00123',
      profile: const OutputProfile.video(VideoQuality.original),
      destination: destination,
    );
    final attempt = jobs.startAttempt(job);
    final ledger = db.connection.select(
      'SELECT * FROM schema_migrations ORDER BY version',
    );
    final secondInstance = SqliteInfrastructureSettings(file.path);
    expect((await secondInstance.initialize()).problem, isNull);
    expect((await secondInstance.load()).destination?.value, destination.value);
    expect(await appearance.read(), AppearancePreference.dark);

    final reopened = MediaDatabase.open(file);
    addTearDown(reopened.close);
    final reopenedJobs = SqliteJobRepository(reopened);
    expect(
      reopened.connection.select(
        'SELECT * FROM schema_migrations ORDER BY version',
      ),
      ledger,
    );
    expect(reopenedJobs.find(job)?.status, JobStatus.downloading);
    expect(reopenedJobs.attempts(job).single.id, attempt);
    expect(reopenedJobs.attempts(job).single.endedAt, isNull);
  });

  test('informa corrupção e preserva o arquivo existente', () async {
    final contents = List<int>.filled(2048, 0x41);
    file.parent.createSync();
    file.writeAsBytesSync(contents);
    final settings = SqliteInfrastructureSettings(file.path);

    for (var attempt = 0; attempt < 2; attempt++) {
      final status = await settings.initialize();
      expect(status.problem, DatabaseProblem.corrupt);
      expect(status.schemaVersion, isNull);
      expect(file.readAsBytesSync(), contents);
    }
  });

  test(
    'permite nova abertura depois que o diretório volta a ficar disponível',
    () async {
      final obstruction = File(file.parent.path)..writeAsStringSync('fixture');
      final settings = SqliteInfrastructureSettings(file.path);
      expect(
        (await settings.initialize()).problem,
        DatabaseProblem.unavailable,
      );
      obstruction.deleteSync();
      expect((await settings.initialize()).problem, isNull);
    },
  );

  test(
    'chamadas concorrentes compartilham a abertura e instâncias não duplicam a migração',
    () async {
      for (var round = 0; round < 3; round++) {
        final fresh = File.fromUri(
          temporary.uri.resolve('data/startup-$round.db'),
        );
        final first = SqliteInfrastructureSettings(fresh.path);
        final second = SqliteInfrastructureSettings(fresh.path);

        final opening = first.initialize();
        expect(identical(opening, first.initialize()), isTrue);
        final results = await Future.wait([opening, second.initialize()]);
        expect(results.map((status) => status.problem), [null, null]);

        final db = MediaDatabase.open(fresh);
        try {
          expect(
            db.connection
                .select(
                  'SELECT version FROM schema_migrations ORDER BY version',
                )
                .map((row) => row['version']),
            List.generate(mediaMigrations.length, (index) => index + 1),
          );
        } finally {
          db.close();
        }
      }
    },
  );
}
