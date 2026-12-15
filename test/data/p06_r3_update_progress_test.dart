import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/services/infrastructure/application_update_journal.dart';
import 'package:mediaflow/services/infrastructure/application_updates.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

import '../fixtures/update_fixture_zip.dart';

void main() {
  test(
    'valida o manifesto com um callback de progresso ligado ao isolate local',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mediaflow-r3-progress-',
      );
      addTearDown(() => root.delete(recursive: true));
      final database = p.join(root.path, 'fixture.db');
      final settings = SqliteInfrastructureSettings(database);
      expect((await settings.initialize()).schemaVersion, 14);
      final archive = _LocalArchive(applicationFixtureArchive(schema: 13));
      final release = (
        component: UpdateComponent.mediaFlow,
        version: '0.1.1',
        tag: 'v0.1.1',
        publishedAt: DateTime.utc(2026),
        asset: 'MediaFlow-Windows-x64.zip',
        sha256: sha256.convert(archive.bytes).toString(),
        size: archive.bytes.length,
      );
      final updater = ApplicationUpdates(database, archive, const _NoProcess());
      final events = ReceivePort();
      addTearDown(events.close);
      final progress = events.first;
      final lock = await File(
        p.join(root.path, 'execution.lock'),
      ).open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.exclusive, 0, 1);
        await expectLater(
          updater.prepareWhileHeld(
            release,
            '0.1.0',
            ProcessCancellation(),
            (done, total) => events.sendPort.send((done, total)),
          ),
          throwsA(
            isA<UpdateFailure>().having(
              (error) => error.problem,
              'problem',
              UpdateProblem.incompatible,
            ),
          ),
        );
      } finally {
        await lock.close();
      }
      expect(await progress, (archive.bytes.length, archive.bytes.length));
      final selection = await updater.journal.read();
      expect(selection?.phase, ApplicationUpdatePhase.recovery);
      expect(selection?.active, isNull);
    },
    skip: !Platform.isWindows,
  );
}

final class _LocalArchive implements ReleaseSource {
  const _LocalArchive(this.bytes);

  final List<int> bytes;

  @override
  Future<OfficialRelease?> latest(
    UpdateComponent component,
    ProcessCancellation signal,
  ) async => null;

  @override
  Future<void> download(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress,
  ) async {
    await output.writeAsBytes(bytes, flush: true);
    progress(bytes.length, bytes.length);
  }

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) => throw StateError('O pacote de teste não requer assinatura yt-dlp.');
}

final class _NoProcess implements ProcessRunner {
  const _NoProcess();

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) => throw StateError('Esquema incompatível alcançou a execução.');
}
