import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/desktop_session.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/data/sqlite/sqlite_authorized_queue.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_job_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_library_repository.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/domain/settings/desktop_preference.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mediaflow-p07-test-');
    file = File(p.join(directory.path, 'test.sqlite'));
  });
  tearDown(() => directory.delete(recursive: true));

  test('migração P07 preserva SQLite 14 preenchido e defaults', () async {
    final previous = MediaDatabase.open(
      file,
      migrations: mediaMigrations.take(14).toList(),
    );
    previous.connection.execute(
      "INSERT INTO settings VALUES('destination',?)",
      [r'C:\Destino sintético'],
    );
    previous.connection.execute(
      "INSERT INTO authorized_batches(id,authorized_at,keep_original,conversion_preferences,state) VALUES(1,10,0,'{}','paused')",
    );
    previous.close();
    final settings = SqliteInfrastructureSettings(file.path);
    expect(await settings.loadDesktopPreferences(), isEmpty);
    await settings.saveDesktopPreference(DesktopPreference.clipboard, true);
    await settings.saveDesktopPreference(DesktopPreference.notifications, true);
    await settings.saveDesktopPreference(DesktopPreference.clipboard, false);
    final reopened = SqliteInfrastructureSettings(file.path);
    expect(await reopened.loadDesktopPreferences(), {
      DesktopPreference.notifications,
    });
    expect(
      (await reopened.loadManual())
          .paths[InfrastructurePath.destination]
          ?.value,
      r'C:\Destino sintético',
    );
    final db = MediaDatabase.open(file);
    try {
      expect(db.versions.schemaVersion, 15);
      expect(
        db.connection.select('PRAGMA integrity_check').single.values.single,
        'ok',
      );
      expect(db.connection.select('PRAGMA foreign_key_check'), isEmpty);
      expect(
        db.connection.select('PRAGMA journal_mode').single.values.single,
        'wal',
      );
      expect(
        db.connection
            .select('SELECT state FROM authorized_batches')
            .single['state'],
        'paused',
      );
    } finally {
      db.close();
    }
  });

  test('sugestão guarda somente URL canônica e descarta eventos repetidos', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final suggestions = container.read(clipboardSuggestionProvider.notifier);
    suggestions.receive(
      'MARCADOR_SINTETICO_SEM_CREDENCIAL\n'
      'https://fake.example/watch?v=aBcDeFg1234',
    );
    expect(container.read(clipboardSuggestionProvider), isEmpty);
    suggestions.receive(
      'MARCADOR\nhttps://youtu.be/aBcDeFg1234?si=MARCADOR\n'
      'https://youtube.com/watch?v=aBcDeFg1234',
    );
    expect(container.read(clipboardSuggestionProvider), [
      'https://www.youtube.com/watch?v=aBcDeFg1234',
    ]);
    suggestions.clear();
    suggestions.receive('https://youtu.be/aBcDeFg1234?si=outro');
    expect(container.read(clipboardSuggestionProvider), isEmpty);
    suggestions.disable();
    suggestions.receive(
      'https://youtu.be/aBcDeFg1234\n'
      'https://www.youtube.com/playlist?list=PL123',
    );
    expect(container.read(clipboardSuggestionProvider), hasLength(2));
  });

  test('notificação deriva de fechamento persistido e ignora histórico', () async {
    final db = MediaDatabase.open(file);
    final jobs = SqliteJobRepository(db);
    final library = SqliteLibraryRepository(db);
    final destination = WindowsPath.parse(r'C:\P07-fixture');
    library.saveVideo((
      id: 'aBcDeFg1234',
      title: 'Título sintético',
      channel: null,
      durationMs: null,
    ));
    final id = jobs.enqueue(
      videoId: 'aBcDeFg1234',
      profile: const OutputProfile.video(VideoQuality.original),
      destination: destination,
    );
    db.connection.execute(
      "INSERT INTO authorized_batches(id,authorized_at,keep_original,conversion_preferences,state) VALUES(1,10,0,'{}','running')",
    );
    db.connection.execute(
      "INSERT INTO authorized_batch_jobs(batch_id,position,job_id,playlist_id) VALUES(1,1,?,'PL123')",
      [id],
    );
    db.close();
    final store = SqliteAuthorizedQueue(file.path);
    final before = await store.desktopEventCursor();
    await store.consumed(1, id, ExecutionStage.done);
    expect(await store.desktopOutcome(1, before), isNull);
    await store.pause(1, null);
    final ending = (await store.desktopOutcome(1, before))!;
    expect(ending.completedPlaylists, 1);
    expect(desktopNotification(ending), 'Playlist concluída. 1 de 1 itens.');
    expect(await store.desktopOutcome(1, ending.event), isNull);
    expect(
      await store.desktopOutcome(1, await store.desktopEventCursor()),
      isNull,
    );
  });

  test('aviso agrega falhas e separa bloqueio de pausa', () {
    DesktopBatchOutcome outcome({
      bool completed = false,
      int failures = 0,
      ExecutionIssue? issue,
    }) => (
      event: 1,
      completed: completed,
      total: 50,
      succeeded: 48,
      failures: failures,
      completedPlaylists: 0,
      issue: issue,
    );
    expect(desktopNotification(outcome(issue: ExecutionIssue.paused)), isNull);
    expect(
      desktopNotification(outcome(issue: ExecutionIssue.providerLimit)),
      'Fila bloqueada. Abra o MediaFlow para verificar.',
    );
    expect(
      desktopNotification(outcome(completed: true, failures: 2)),
      'Lote encerrado. 48 concluídos e 2 com falha.',
    );
  });
}
