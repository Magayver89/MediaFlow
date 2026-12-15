// Ensaios locais com cópias dos binários já validados. Nenhuma opção real é alterada.
import 'dart:io';

import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/managed_bundle.dart';
import 'package:mediaflow/services/infrastructure/managed_engine_updates.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/infrastructure/original_engine_configuration.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length != 2 && (args.length != 3 || args.last != '--rollback')) {
    stderr.writeln('Informe o host nativo e a pasta dos motores de fixture.');
    exitCode = 2;
    return;
  }
  final root = await Directory.systemTemp.createTemp(
    'mediaflow-engine-restore-',
  );
  try {
    final runner = WindowsProcessRunner(
      launcher: WindowsPath.parse(args.first, localOnly: true),
    );
    for (final component in UpdateComponent.values.where(
      (kind) => kind.engines.isNotEmpty,
    )) {
      final directory = await Directory(
        p.join(root.path, component.name),
      ).create();
      await _restore(
        component,
        directory,
        args[1],
        runner,
        rollback: args.length == 3,
      );
      stdout.writeln(
        '${component.label}: restauração verificada e mudança de identidade recusada.',
      );
    }
  } finally {
    await root.delete(recursive: true);
  }
}

Future<void> _restore(
  UpdateComponent component,
  Directory root,
  String source,
  ProcessRunner runner, {
  required bool rollback,
}) async {
  final settings = SqliteInfrastructureSettings(p.join(root.path, 'lab.db'));
  final store = SqliteManagedUpdates(settings.location);
  final engine = EngineManager(runner, const WindowsEngineFiles());
  final signal = ProcessCancellation();
  final external = await Directory(p.join(root.path, 'manual')).create();
  for (final kind in component.engines) {
    await File(
      p.join(source, kind.executable),
    ).copy(p.join(external.path, kind.executable));
  }
  await settings.setPath(
    InfrastructurePath.engineDirectory,
    WindowsPath.parse(external.path, localOnly: true),
  );
  final manual = await settings.loadManual();
  final original = await captureOriginalEngines(
    component,
    manual,
    engine,
    signal,
  );
  final status = await engine.inspectEngine(component.engines.first, manual);
  if (status.state != EngineState.available || status.version == null) {
    throw StateError('Motor de fixture indisponível');
  }
  final version = status.version!;
  final rootPath = managedRoot(settings.location);
  Future<ManagedBundle> selectFixture({required bool captureOriginal}) async {
    final bundle = await withPinnedUpdateDirectory(rootPath, (parent) async {
      final folder = await Directory(parent.path.value).createTemp('bundle-');
      return withPinnedUpdateDirectory(WindowsPath.parse(folder.path), (
        stage,
      ) async {
        final stamps = <EngineKind, ArtifactStamp>{};
        for (final kind in component.engines) {
          await File(
            p.join(external.path, kind.executable),
          ).copy(stage.file(kind.executable).value);
          stamps[kind] = await stage.withFile(
            kind.executable,
            (stamp) async => stamp,
          );
        }
        return ManagedBundle(
          version,
          p.windows.basename(folder.path),
          stage.physicalKey,
          'a' * 64,
          stamps,
        );
      });
    }, create: true);
    final current = await store.selection(component);
    final stageId = await store.stage((
      component: component,
      version: version,
      tag: version,
      publishedAt: DateTime.utc(2026),
      asset: null,
      sha256: null,
      size: null,
    ), 'fixture');
    await store.activate(
      component,
      stageId,
      bundle.encode(),
      current,
      original: captureOriginal ? original : null,
    );
    return bundle;
  }

  final previous = await selectFixture(captureOriginal: true);
  final active = rollback
      ? await selectFixture(captureOriginal: false)
      : previous;
  final service = ManagedEngineUpdates(
    settings,
    store,
    const OfficialReleases(),
    runner,
    engine,
  );
  final originalFile = File(
    p.join(external.path, component.engines.first.executable),
  );
  final backup = await originalFile.rename(
    p.join(external.path, 'preserved.bin'),
  );
  // Os bytes são iguais, mas a cópia tem outra identidade no NTFS.
  final altered = await backup.copy(originalFile.path);
  final lock = await File(
    p.join(root.path, 'execution.lock'),
  ).open(mode: FileMode.append);
  await lock.lock(FileLock.exclusive, 0, 1);
  try {
    if (rollback) {
      await service.rollbackWhileHeld(component, signal);
      if (await store.selection(component) !=
          (active: previous.encode(), previous: active.encode())) {
        throw StateError('O rollback deve trocar os dois conjuntos completos.');
      }
      await previous.withVerified(rootPath, (_) async {});
      await active.withVerified(rootPath, (_) async {});
      stdout.writeln(
        '${component.label}: rollback físico validado com duas cópias da versão $version.',
      );
    }
    final selected = (await store.selection(component)).active;
    try {
      await service.restoreOriginalWhileHeld(component, signal);
      throw StateError('A alteração física não foi recusada');
    } on UpdateFailure catch (error) {
      if (error.problem != UpdateProblem.originalChanged) rethrow;
    }
    if ((await store.selection(component)).active != selected) {
      throw StateError('A seleção gerenciada mudou');
    }
    await altered.delete();
    await backup.rename(originalFile.path);
    await service.restoreOriginalWhileHeld(component, signal);
    final restored = await settings.load();
    final states = await Future.wait(
      component.engines.map((kind) => engine.inspectEngine(kind, restored)),
    );
    if ((await store.selection(component)).active != null ||
        restored.engineDirectory?.identity !=
            WindowsPath.parse(external.path).identity ||
        states.any((state) => state.state != EngineState.available)) {
      throw StateError('Configuração manual não restaurada por inteiro');
    }
  } finally {
    await lock.close();
  }
}
