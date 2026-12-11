import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/artifact_observation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temporary;
  late WindowsPath parent;
  late WindowsPath target;
  late File existing;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp(
      'mediaflow-native-publish-',
    );
    addTearDown(() => temporary.delete(recursive: true));
    parent = WindowsPath.parse(temporary.path);
    target = WindowsPath.parse(p.join(temporary.path, 'Título original.mp4'));
    existing = File(target.value);
  });

  Future<WindowsStage> setup({ArtifactStamp? old}) async {
    final (_, key) = await const WindowsPlanningPaths().directory(parent, null);
    final stage = await const WindowsPublication().createStage(
      ExecutionPlan(
        id: 1,
        videoId: 'aBcDeFg1234',
        title: 'Título original',
        profile: const OutputProfile.video(VideoQuality.original),
        directory: parent,
        directoryKey: key,
        file: target,
        fileKey: p.windows.join(key, 'Título original.mp4').toLowerCase(),
        playlistId: null,
        subtitlesPending: false,
        replacement: old,
      ),
    );
    addTearDown(stage.close);
    return stage;
  }

  final conflict = isA<ExecutionFailure>().having(
    (e) => e.issue,
    'issue',
    ExecutionIssue.conflict,
  );
  final changed = isA<ExecutionFailure>().having(
    (e) => e.issue,
    'issue',
    ExecutionIssue.changed,
  );
  const media = MediaExpectation(format: 'mp4', height: 720);

  test(
    'staging só aceita exclusão vazia por handle com a identidade original',
    () async {
      final stage = await setup();
      final identity = stage.physicalKey;
      final other = File(stage.file('arquivo-desconhecido.txt').value);
      await other.writeAsString('preservar');
      expect(stage.removeEmpty('file-id:incompatível'), isFalse);
      expect(stage.removeEmpty(identity), isFalse);
      expect(await other.readAsString(), 'preservar');
      await other.delete();
      final path = stage.directory.path;
      stage.close();
      expect(
        removeRecordedEmptyStage(path, parent.value, 'file-id:incompatível'),
        isFalse,
      );
      expect(Directory(path).existsSync(), isTrue);
      final moved = Directory(
        path,
      ).renameSync(p.join(parent.value, 'staging-movido'));
      final replacement = Directory(path)..createSync();
      expect(removeRecordedEmptyStage(path, parent.value, identity), isFalse);
      expect(replacement.existsSync(), isTrue);
      replacement.deleteSync();
      moved.renameSync(path);
      expect(removeRecordedEmptyStage(path, parent.value, identity), isTrue);
      expect(Directory(path).existsSync(), isFalse);
    },
    skip: !Platform.isWindows,
  );

  test(
    'recusa bytes alterados com mesmo tamanho antes do FFprobe',
    () async {
      final workspace = await setup();
      final origin = workspace.file('original.input');
      final copy = workspace.file('copia.mp4');
      await File(origin.value).writeAsString('origem fiel', flush: true);
      final original = (await observeArtifact(origin))!;
      final against = await workspace.copyVerified(origin, original, copy);
      await File(copy.value).writeAsString('outra midia', flush: true);
      expect(await File(copy.value).length(), against.bytes);
      await expectLater(
        workspace.withVerifiedFile(copy, (_) async {
          fail('FFprobe não deve receber bytes divergentes');
        }, expected: against),
        throwsA(changed),
      );
      expect(await observeArtifact(origin), original);
    },
    skip: !Platform.isWindows,
  );

  test(
    'impede troca de identidade da cópia depois da validação',
    () async {
      final workspace = await setup();
      final origin = workspace.file('original.input');
      final copy = workspace.file('copia.mp4');
      await File(origin.value).writeAsString('cópia original', flush: true);
      final original = (await observeArtifact(origin))!;
      final against = await workspace.copyVerified(origin, original, copy);
      final validated = await workspace.withVerifiedFile(
        copy,
        (stamp) async => stamp,
        expected: against,
      );
      await File(copy.value).rename(workspace.file('copia-anterior.mp4').value);
      await File(origin.value).copy(copy.value);
      expect((await observeArtifact(copy))!.sha256, against.sha256);
      await expectLater(
        workspace.publish(
          copy,
          validated,
          media,
          prepare: (_) async => fail('Não deve registrar intenção'),
          complete: (_) async => fail('Não deve publicar'),
        ),
        throwsA(changed),
      );
      expect(await observeArtifact(origin), original);
      expect(await existing.exists(), isFalse);
    },
    skip: !Platform.isWindows,
  );

  test(
    'falta de origem e falha ao criar cópia preservam o destino',
    () async {
      final workspace = await setup();
      final origin = workspace.file('original.input');
      final copy = workspace.file('copia.mp4');
      await File(origin.value).writeAsString('origem fiel', flush: true);
      final original = (await observeArtifact(origin))!;
      await File(copy.value).writeAsString('arquivo independente', flush: true);
      await expectLater(
        workspace.copyVerified(origin, original, copy),
        throwsA(isA<ExecutionFailure>()),
      );
      expect(await observeArtifact(origin), original);
      expect(await File(copy.value).readAsString(), 'arquivo independente');
      await File(origin.value).rename(workspace.file('preservada.input').value);
      await expectLater(
        workspace.copyVerified(
          origin,
          original,
          workspace.file('recusada.mp4'),
        ),
        throwsA(
          isA<ExecutionFailure>().having(
            (e) => e.issue,
            'issue',
            ExecutionIssue.reuse,
          ),
        ),
      );
      expect(
        await File(workspace.file('recusada.mp4').value).exists(),
        isFalse,
      );
    },
    skip: !Platform.isWindows,
  );

  test('cancela uma cópia grande após iniciar a gravação', () async {
    final workspace = await setup();
    final origin = workspace.file('original.input');
    final output = workspace.file('copia.mp4');
    final handle = await File(origin.value).open(mode: FileMode.write);
    await handle.truncate(128 << 20);
    await handle.close();
    final original = (await observeArtifact(origin))!;
    final signal = ProcessCancellation();
    final timer = Timer.periodic(const Duration(milliseconds: 2), (_) {
      if (File(output.value).existsSync()) signal.cancel();
    });
    try {
      await expectLater(
        workspace.copyVerified(origin, original, output, cancellation: signal),
        throwsA(
          isA<ExecutionFailure>().having(
            (e) => e.issue,
            'issue',
            ExecutionIssue.cancelled,
          ),
        ),
      );
    } finally {
      timer.cancel();
    }
    expect(await observeArtifact(origin), original);
    expect(await existing.exists(), isFalse);
    expect(signal.isCancelled, isTrue);
  }, skip: !Platform.isWindows);

  test(
    'reaproveita por cópia independente e recusa uma origem alterada',
    () async {
      final stage = await setup();
      final original = WindowsPath.parse(p.join(temporary.path, 'origem.mp4'));
      await File(original.value).writeAsString('versão original', flush: true);
      final stamp = (await observeArtifact(original))!;
      final copy = stage.file('copia.mp4');
      await stage.copyVerified(original, stamp, copy);
      final observed = (await observeArtifact(copy))!;
      expect(observed.sha256, stamp.sha256);
      expect(observed.physicalKey, isNot(stamp.physicalKey));
      await File(original.value).writeAsString('versão alterada', flush: true);
      final rejected = stage.file('recusada.mp4');
      await expectLater(
        stage.copyVerified(original, stamp, rejected),
        throwsA(
          isA<ExecutionFailure>().having(
            (e) => e.issue,
            'issue',
            ExecutionIssue.reuse,
          ),
        ),
      );
      expect(await File(rejected.value).exists(), isFalse);
    },
    skip: !Platform.isWindows,
  );
  Future<(WindowsPath, ArtifactStamp)> source(WindowsStage stage) async {
    final file = stage.file('validado.mp4');
    await File(file.value).writeAsString('mídia nova verificada', flush: true);
    return (file, (await observeArtifact(file))!);
  }

  test(
    'publica arquivo inexistente por handle e preserva a identidade',
    () async {
      final stage = await setup();
      final (staged, observation) = await source(stage);
      var prepared = false;
      await stage.publish(
        staged,
        observation,
        media,
        prepare: (intent) async {
          expect(await existing.exists(), isFalse);
          expect(intent.observation, observation);
          prepared = true;
        },
        complete: (intent) async {
          expect(prepared, isTrue);
          expect(intent.backup, isNull);
        },
      );
      expect(await existing.readAsString(), 'mídia nova verificada');
      expect(
        (await observeArtifact(target))!.physicalKey,
        observation.physicalKey,
      );
      expect(await File(staged.value).exists(), isFalse);
    },
    skip: !Platform.isWindows,
  );

  test(
    'preserva arquivo existente e o surgido entre intenção e rename',
    () async {
      final stage = await setup();
      final (staged, observation) = await source(stage);
      await existing.writeAsString('preexistente');
      await expectLater(stage.checkTarget(), throwsA(conflict));
      await existing.delete();
      await expectLater(
        stage.publish(
          staged,
          observation,
          media,
          prepare: (_) => existing.writeAsString('concorrente'),
          complete: (_) async => fail('não deve confirmar'),
        ),
        throwsA(conflict),
      );
      expect(await existing.readAsString(), 'concorrente');
      expect(await File(staged.value).readAsString(), 'mídia nova verificada');
    },
    skip: !Platform.isWindows,
  );

  test(
    'substituição autorizada preserva a mídia anterior no backup',
    () async {
      await existing.writeAsString('mídia anterior');
      final old = (await observeArtifact(target))!;
      final stage = await setup(old: old);
      final (staged, observation) = await source(stage);
      await stage.checkTarget();
      String? backup;
      await stage.publish(
        staged,
        observation,
        media,
        prepare: (intent) async => backup = intent.backup,
        complete: (_) async => expect(backup, isNotNull),
      );
      expect(await existing.readAsString(), 'mídia nova verificada');
      expect(await File(backup!).readAsString(), 'mídia anterior');
      expect(
        (await observeArtifact(WindowsPath.parse(backup!)))!.sha256,
        old.sha256,
      );
    },
    skip: !Platform.isWindows,
  );

  test('detecta bytes diferentes com mesmo tamanho e data', () async {
    await existing.writeAsString('antes');
    final old = (await observeArtifact(target))!;
    final stamp = await existing.lastModified();
    final stage = await setup(old: old);
    final (staged, observation) = await source(stage);
    await existing.writeAsString('outro');
    await existing.setLastModified(stamp);
    await expectLater(
      stage.publish(
        staged,
        observation,
        media,
        prepare: (_) async => fail('não deve registrar intenção'),
        complete: (_) async => fail('não deve confirmar'),
      ),
      throwsA(changed),
    );
    expect(await existing.readAsString(), 'outro');
    expect(await File(staged.value).exists(), isTrue);
  }, skip: !Platform.isWindows);

  test(
    'preserva o alvo e o staging se a intenção falhar, preserva backup se confirmação falhar',
    () async {
      await existing.writeAsString('original');
      final old = (await observeArtifact(target))!;
      final stage = await setup(old: old);
      final (staged, observation) = await source(stage);
      await expectLater(
        stage.publish(
          staged,
          observation,
          media,
          prepare: (_) async => throw StateError('fixture'),
          complete: (_) async => fail('não deve confirmar'),
        ),
        throwsStateError,
      );
      expect(await existing.readAsString(), 'original');
      expect(await File(staged.value).exists(), isTrue);
      String? backup;
      await expectLater(
        stage.publish(
          staged,
          observation,
          media,
          prepare: (intent) async => backup = intent.backup,
          complete: (_) async => throw StateError('fixture'),
        ),
        throwsA(
          isA<ExecutionFailure>().having(
            (e) => e.issue,
            'issue',
            ExecutionIssue.database,
          ),
        ),
      );
      expect(await existing.readAsString(), 'mídia nova verificada');
      expect(await File(backup!).readAsString(), 'original');
    },
    skip: !Platform.isWindows,
  );

  test(
    'bloqueia junction e substituição de arquivo com hard link',
    () async {
      await existing.writeAsString('original');
      final alias = p.join(temporary.path, 'alias.mp4');
      final actual = await Directory(
        p.join(temporary.path, 'pasta real'),
      ).create();
      final junction = p.join(temporary.path, 'atalho');
      final shell = p.windows.join(
        Platform.environment['SystemRoot']!,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      );
      final run = await Process.run(
        shell,
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'$ErrorActionPreference="Stop"; New-Item -ItemType HardLink -Path $env:MF_ALIAS -Target $env:MF_TARGET | Out-Null; '
              r'New-Item -ItemType Junction -Path $env:MF_JUNCTION -Target $env:MF_DIR | Out-Null',
        ],
        environment: {
          'MF_ALIAS': alias,
          'MF_TARGET': existing.path,
          'MF_JUNCTION': junction,
          'MF_DIR': actual.path,
        },
      );
      expect(run.exitCode, 0, reason: run.stderr.toString());
      final stamp = (await observeArtifact(target))!;
      await expectLater(
        (await setup(old: stamp)).checkTarget(),
        throwsA(conflict),
      );
      final folder = WindowsPath.parse(junction);
      final file = WindowsPath.parse(p.join(junction, 'novo.mp4'));
      final (_, key) = await const WindowsPlanningPaths().directory(
        folder,
        null,
      );
      await expectLater(
        const WindowsPublication().createStage(
          ExecutionPlan(
            id: 1,
            videoId: 'aBcDeFg1234',
            title: 'novo',
            profile: const OutputProfile.video(VideoQuality.original),
            directory: folder,
            directoryKey: key,
            file: file,
            fileKey: file.identity,
            playlistId: null,
            subtitlesPending: false,
          ),
        ),
        throwsA(
          isA<ExecutionFailure>().having(
            (e) => e.issue,
            'issue',
            ExecutionIssue.unsupportedDestination,
          ),
        ),
      );
      expect(await File(alias).readAsString(), 'original');
    },
    skip: !Platform.isWindows,
  );
}
