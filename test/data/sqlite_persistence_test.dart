import 'dart:io';
import 'dart:isolate';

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
import 'package:sqlite3/sqlite3.dart';

const _video = (
  id: "000123'?",
  title: 'Vídeo original',
  channel: 'Canal',
  durationMs: 123,
);
const _profile = OutputProfile.video(VideoQuality.original);
final _destination = WindowsPath.parse(r'C:\Vídeos\Originais');

String _compete(String path) {
  final database = MediaDatabase.open(File(path));
  try {
    SqliteJobRepository(
      database,
    ).enqueue(videoId: _video.id, profile: _profile, destination: _destination);
    return 'inserted';
  } on DuplicateActiveJob {
    return 'duplicate';
  } finally {
    database.close();
  }
}

void main() {
  late Directory temp;
  late File file;
  setUp(() {
    temp = Directory.systemTemp.createTempSync('mediaflow-db-test-');
    file = File.fromUri(temp.uri.resolve('data/mediaflow.db'));
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test('P05 migra lote v9 preenchido e reverte migrações após falha', () {
    final v9 = mediaMigrations.take(9).toList();
    final legacy = MediaDatabase.open(file, migrations: v9);
    SqliteLibraryRepository(legacy).saveVideo(_video);
    final db = legacy.connection;
    db.execute("INSERT INTO playlists VALUES ('playlist-v9','Lista aprovada')");
    db.execute(
      '''
      INSERT INTO jobs(id,youtube_id,playlist_id,position,output_profile,output_format,
        quality,destination,destination_key,status,created_at,updated_at)
      VALUES (42,?,'playlist-v9',7,'mp4','mp4','original',?,?,'queued',1,1)
    ''',
      [_video.id, _destination.value, _destination.identity],
    );
    db.execute(
      "INSERT INTO authorized_batches VALUES (10,1,0,'{}','running',NULL)",
    );
    db.execute('INSERT INTO authorized_batch_jobs VALUES (10,1,42,NULL)');
    legacy.close();

    expect(
      () => MediaDatabase.open(
        file,
        migrations: [
          ...mediaMigrations.take(11),
          const Migration(12, 'broken', 'INSERT INTO missing VALUES (1);'),
        ],
      ),
      throwsA(isA<DatabaseFailure>()),
    );
    final unchanged = MediaDatabase.open(file, migrations: v9);
    expect(unchanged.versions.schemaVersion, 9);
    expect(
      unchanged.connection
          .select('SELECT job_id FROM authorized_batch_jobs')
          .single['job_id'],
      42,
    );
    expect(
      unchanged.connection.select(
        "SELECT name FROM sqlite_schema WHERE name='queue_settings'",
      ),
      isEmpty,
    );
    unchanged.close();

    final migrated = MediaDatabase.open(file);
    addTearDown(migrated.close);
    expect(migrated.versions.schemaVersion, mediaMigrations.last.version);
    final active = migrated.connection
        .select('SELECT * FROM authorized_batch_jobs')
        .single;
    expect(active['job_id'], 42);
    expect(active['playlist_id'], 'playlist-v9');
    expect(active['occurrence'], 7);
    expect(active['outcome'], isNull);
    expect(
      migrated.connection
          .select('SELECT download_limit FROM authorized_batches')
          .single
          .values
          .single,
      1,
    );
    expect(
      migrated.connection.select('PRAGMA integrity_check').single.values.single,
      'ok',
    );
    expect(migrated.connection.select('PRAGMA foreign_key_check'), isEmpty);
    expect(
      migrated.connection.select('PRAGMA journal_mode').single.values.single,
      'wal',
    );
  });

  test('cria, reabre e preserva migração, chaves estrangeiras e WAL', () {
    final create = MediaDatabase.open(file, migrations: initialMigrations);
    SqliteLibraryRepository(create).saveVideo(_video);
    final tables = create.connection
        .select(
          "SELECT name FROM sqlite_schema WHERE type='table' ORDER BY name",
        )
        .map((row) => row['name'])
        .toList();
    expect(tables, [
      'artifacts',
      'job_attempts',
      'jobs',
      'playlist_items',
      'playlists',
      'schema_migrations',
      'settings',
      'subtitles',
      'videos',
    ]);
    final migration = create.connection
        .select('SELECT * FROM schema_migrations')
        .single;
    expect(
      create.connection.select('PRAGMA journal_mode').single.values.single,
      'wal',
    );
    expect(
      create.connection.select('PRAGMA busy_timeout').single.values.single,
      3000,
    );
    expect(
      create.connection.select('PRAGMA foreign_keys').single.values.single,
      1,
    );
    create.close();

    final reopened = MediaDatabase.open(file, migrations: initialMigrations);
    addTearDown(reopened.close);
    expect(reopened.versions.schemaVersion, 1);
    expect(reopened.versions.sqliteVersion, matches(r'^\d+\.\d+\.\d+$'));
    expect(
      reopened.connection.select('SELECT * FROM schema_migrations').single,
      migration,
    );
    expect(SqliteLibraryRepository(reopened).findVideo(_video.id), _video);
  });

  test('reverte a migração inteira quando uma instrução falha', () {
    MediaDatabase.open(file, migrations: initialMigrations).close();
    expect(
      () => MediaDatabase.open(
        file,
        migrations: [
          ...initialMigrations,
          const Migration(
            2,
            'broken',
            'CREATE TABLE to_rollback(id INTEGER); INSERT INTO missing VALUES (1);',
          ),
        ],
      ),
      throwsA(isA<DatabaseFailure>()),
    );
    final reopened = MediaDatabase.open(file, migrations: initialMigrations);
    addTearDown(reopened.close);
    expect(reopened.versions.schemaVersion, 1);
    expect(
      reopened.connection.select(
        "SELECT name FROM sqlite_schema WHERE name='to_rollback'",
      ),
      isEmpty,
    );
  });

  test(
    'aceita repetição em playlists e mantém dados anteriores se a atualização falhar',
    () {
      final db = MediaDatabase.open(file);
      addTearDown(db.close);
      final repo = SqliteLibraryRepository(db)..saveVideo(_video);
      final items = [
        (position: 1, videoId: _video.id),
        (position: 3, videoId: _video.id),
      ];
      repo.savePlaylist((id: 'PL1', title: 'Primeira'), items);
      repo.savePlaylist((id: 'PL2', title: 'Segunda'), items);
      expect(repo.listPlaylistItems('PL1'), items);
      expect(repo.listPlaylistItems('PL2'), items);
      expect(
        () => repo.savePlaylist(
          (id: 'PL1', title: 'Inválida'),
          [(position: 1, videoId: 'ausente')],
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(repo.findPlaylist('PL1')?.title, 'Primeira');
      expect(repo.listPlaylistItems('PL1'), items);
      expect(
        WindowsPath.parse(r'c:/VÍDEOS/../Vídeos/ORIGINAIS/').identity,
        _destination.identity,
      );
    },
  );

  test(
    'índice parcial impede a mesma tarefa concorrente entre isolates',
    () async {
      final db = MediaDatabase.open(file);
      SqliteLibraryRepository(db).saveVideo(_video);
      db.close();
      final path = file.path;
      final results = await Future.wait([
        Isolate.run(() => _compete(path)),
        Isolate.run(() => _compete(path)),
      ]);
      expect(results, unorderedEquals(['inserted', 'duplicate']));
      final reopened = MediaDatabase.open(file);
      addTearDown(reopened.close);
      final jobs = SqliteJobRepository(reopened);
      for (final profile in [
        const OutputProfile.video(VideoQuality.low),
        OutputProfile.audio(192),
      ]) {
        expect(
          jobs.enqueue(
            videoId: _video.id,
            profile: profile,
            destination: _destination,
          ),
          greaterThan(1),
        );
      }
      expect(
        () => jobs.enqueue(
          videoId: _video.id,
          profile: _profile,
          destination: WindowsPath.parse(r'c:/vídeos/ORIGINAIS/'),
        ),
        throwsA(isA<DuplicateActiveJob>()),
      );
    },
  );

  test(
    'reconcilia tentativa interrompida e publica apenas em transação válida',
    () {
      final first = MediaDatabase.open(file);
      SqliteLibraryRepository(first).saveVideo(_video);
      final queue = SqliteJobRepository(first);
      final job = queue.enqueue(
        videoId: _video.id,
        profile: _profile,
        destination: _destination,
      );
      queue.startAttempt(job);
      first.close();

      final opened = MediaDatabase.open(file);
      addTearDown(opened.close);
      final jobs = SqliteJobRepository(opened);
      expect(jobs.recoverInterrupted(), 1);
      expect(jobs.recoverInterrupted(), 0);
      expect(jobs.find(job)?.status, JobStatus.interrupted);
      expect(jobs.attempts(job).single.status, JobStatus.interrupted);
      final attempt = jobs.startAttempt(job);
      final artifact = (
        path: WindowsPath.parse(r'C:\Vídeos\Originais\Vídeo original.mp4'),
        bytes: 512,
        height: 1080,
        bitrate: null,
      );
      final subtitle = (
        language: 'pt-BR',
        source: 'official',
        format: 'srt',
        mode: 'separate',
        path: WindowsPath.parse(
          r'C:\Vídeos\Originais\Vídeo original.pt-BR.srt',
        ),
      );
      expect(
        () => jobs.recordSuccess(
          job,
          attempt,
          artifact,
          subtitles: [subtitle, subtitle],
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(jobs.find(job)?.status, JobStatus.downloading);
      expect(jobs.findArtifact(job), isNull);
      jobs.recordSuccess(job, attempt, artifact, subtitles: [subtitle]);
      expect(jobs.find(job)?.status, JobStatus.succeeded);
      expect(jobs.findArtifact(job)?.path.value, artifact.path.value);
      expect(jobs.listSubtitles(job).single.language, 'pt-BR');
      expect(jobs.attempts(job).map((row) => row.number), [1, 2]);
      expect(
        jobs.enqueue(
          videoId: _video.id,
          profile: _profile,
          destination: _destination,
        ),
        isNot(job),
      );
    },
  );

  test('preserva um banco corrompido e informa destino inacessível', () {
    file.parent.createSync();
    final data = List<int>.filled(2048, 0x41);
    file.writeAsBytesSync(data);
    expect(
      () => MediaDatabase.open(file),
      throwsA(
        isA<DatabaseFailure>().having(
          (e) => e.problem,
          'problem',
          DatabaseProblem.corrupt,
        ),
      ),
    );
    expect(file.readAsBytesSync(), data);
    final impossible = File.fromUri(
      Uri.file(file.path + r'\child.db', windows: true),
    );
    expect(
      () => MediaDatabase.open(impossible),
      throwsA(
        isA<DatabaseFailure>().having(
          (e) => e.problem,
          'problem',
          DatabaseProblem.unavailable,
        ),
      ),
    );
  });

  test('preserva tema da P01 e persiste a configuração por usuário', () async {
    final appearance = FileAppearanceRepository(temp);
    await appearance.save(AppearancePreference.dark);
    final original = File.fromUri(
      temp.uri.resolve('appearance.txt'),
    ).readAsBytesSync();
    final configuration = SqliteInfrastructureSettings(file.path);
    final status = await configuration.initialize();
    expect(status.problem, isNull);
    expect(status.schemaVersion, mediaMigrations.last.version);
    await configuration.setPath(InfrastructurePath.destination, _destination);
    final restored = await SqliteInfrastructureSettings(file.path).load();
    expect(restored.destination?.value, _destination.value);
    expect(await appearance.read(), AppearancePreference.dark);
    expect(
      File.fromUri(temp.uri.resolve('appearance.txt')).readAsBytesSync(),
      original,
    );
  });
}
