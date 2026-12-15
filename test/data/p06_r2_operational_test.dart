import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/services/infrastructure/application_update_journal.dart';
import 'package:mediaflow/services/infrastructure/application_updates.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

const _previous = (
  directory: 'app-prior',
  identity: 'volume:1',
  manifestSha256: 'prior',
);
const _candidate = (
  directory: 'app-candidate',
  identity: 'volume:2',
  manifestSha256: 'candidate',
);
const _activation = (challengeHash: 'current', version: '1.0.1', schema: 14);

void main() {
  late Directory profile;
  late File profileDatabase;
  late ApplicationUpdates updater;

  setUp(() async {
    profile = await Directory.systemTemp.createTemp('mediaflow-op-');
    profileDatabase = File(p.join(profile.path, 'profile.db'));
    MediaDatabase.open(profileDatabase).close();
    updater = ApplicationUpdates(
      profileDatabase.path,
      const OfficialReleases(),
      const _ForbiddenRunner(),
      operationalLauncher: (_, _, _, _) async => fail('Candidata relançada'),
    );
    await updater.journal.change(ApplicationUpdatePhase.idle, (
      phase: ApplicationUpdatePhase.health,
      active: _previous,
      previous: null,
      candidate: _candidate,
      rollback: false,
    ));
  });

  tearDown(() async => profile.delete(recursive: true));

  test(
    'saúde preliminar preserva a seleção e exige a prova desta tentativa',
    () async {
      await updater.journal.beginOperational(_activation);
      final reopened = ApplicationUpdateJournal(profileDatabase.path);
      expect(await reopened.pending(), isTrue);
      final provisional = await reopened.operationalState();
      expect(provisional.selection.phase, ApplicationUpdatePhase.opening);
      expect(provisional.selection.active, _previous);
      expect(provisional.selection.candidate, _candidate);
      expect(provisional.activation, _activation);
      for (final invalid in [
        (challengeHash: 'expired', version: '1.0.1', schema: 14),
        (challengeHash: 'current', version: '1.0.0', schema: 14),
        (challengeHash: 'current', version: '1.0.1', schema: 13),
      ]) {
        await expectLater(
          reopened.finishOperational(invalid),
          throwsA(isA<UpdateFailure>()),
        );
        expect((await reopened.read())?.active, _previous);
      }
      await reopened.finishOperational(_activation);
      expect(await reopened.pending(), isFalse);
      final confirmed = await reopened.operationalState();
      expect(confirmed.selection.phase, ApplicationUpdatePhase.confirmed);
      expect(confirmed.selection.active, _candidate);
      expect(confirmed.selection.previous, _previous);
      expect(confirmed.selection.candidate, isNull);
      await expectLater(
        reopened.finishOperational(_activation),
        throwsA(isA<UpdateFailure>()),
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'handoff interrompido bloqueia a fila mesmo com trava da janela candidata',
    () async {
      await updater.journal.beginOperational(_activation);
      final before = await sha256.bind(profileDatabase.openRead()).first;
      final window = await File(updater.lockPath).open(mode: FileMode.append);
      try {
        await window.lock(FileLock.shared, 2, 3);
        expect(await updater.completePending(), isFalse);
        final recovered = await updater.journal.operationalState();
        expect(recovered.selection.phase, ApplicationUpdatePhase.openingFailed);
        expect(recovered.selection.active, _previous);
        expect(recovered.selection.candidate, _candidate);
        expect(recovered.activation, isNull);
        expect(await updater.journal.pending(), isTrue);
        await expectLater(updater.boot(), throwsA(isA<ExecutionFailure>()));
        expect(await sha256.bind(profileDatabase.openRead()).first, before);
      } finally {
        await window.close();
      }
    },
    skip: !Platform.isWindows,
  );

  test(
    'segundo coordenador não recupera uma ativação com o primeiro vivo',
    () async {
      await updater.journal.beginOperational(_activation);
      final coordinator = await File(
        updater.lockPath,
      ).open(mode: FileMode.append);
      try {
        await coordinator.lock(FileLock.exclusive, 0, 2);
        await expectLater(
          updater.completePending(),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          (await updater.journal.read())?.phase,
          ApplicationUpdatePhase.opening,
        );
      } finally {
        await coordinator.close();
      }
      expect(await updater.completePending(), isFalse);
      expect(
        (await updater.journal.read())?.phase,
        ApplicationUpdatePhase.openingFailed,
      );
    },
    skip: !Platform.isWindows,
  );

  test(
    'convite de abertura inválido não retém a trava de janela',
    () async {
      await updater.journal.beginOperational(_activation);
      await expectLater(
        updater.beginOperationalStartup('0' * 48),
        throwsA(isA<UpdateFailure>()),
      );
      final window = await File(updater.lockPath).open(mode: FileMode.append);
      try {
        await window.lock(FileLock.exclusive, 2, 3);
      } finally {
        await window.close();
      }
      expect(
        (await updater.journal.read())?.phase,
        ApplicationUpdatePhase.opening,
      );
    },
    skip: !Platform.isWindows,
  );
}

final class _ForbiddenRunner implements ProcessRunner {
  const _ForbiddenRunner();

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) => throw StateError('Processo não autorizado na fixture');
}
