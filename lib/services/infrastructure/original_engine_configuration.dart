import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../engines/engine_manager.dart';
import '../execution/windows_publication.dart';
import '../process/process_runner.dart';
import 'official_releases.dart';

Future<String> captureOriginalEngines(
  UpdateComponent component,
  InfrastructureSettings manual,
  EngineManager engines,
  ProcessCancellation signal,
) async {
  final members = <String, Object?>{};
  final folder = manual.engineDirectory;
  for (final kind in component.engines) {
    final candidate =
        manual.executable(kind)?.value ??
        (folder == null ? null : p.windows.join(folder.value, kind.executable));
    if (candidate == null) {
      members[kind.name] = null;
      continue;
    }
    final path = WindowsPath.parse(candidate, localOnly: true);
    final root = WindowsPath.parse(
      p.windows.dirname(path.value),
      localOnly: true,
    );
    if (!await File(path.value).exists()) {
      members[kind.name] = {'path': candidate};
      continue;
    }
    members[kind.name] = await withPinnedUpdateDirectory(root, (
      directory,
    ) async {
      return directory.withFile(p.windows.basename(path.value), (stamp) async {
        final status = await engines.inspectEngine(
          kind,
          manual,
          cancellation: signal,
        );
        return {
          'path': candidate,
          if (status.state == EngineState.available &&
              status.version != null) ...{
            'parent': directory.physicalKey,
            'version': status.version,
            'stamp': artifactStampJson(stamp),
          },
        };
      });
    });
  }
  return jsonEncode({
    'configuration': {
      'engineDirectory': manual.engineDirectory?.value,
      for (final kind in component.engines)
        'engine.${kind.name}': manual.executable(kind)?.value,
    },
    'members': members,
  });
}

Future<void> withOriginalEngines(
  UpdateComponent component,
  String proof,
  EngineManager engines,
  ProcessCancellation signal,
  Future<void> Function() apply,
) async {
  final rows =
      (jsonDecode(proof) as Map<String, dynamic>)['members']
          as Map<String, dynamic>;
  if (rows.length != component.engines.length ||
      !component.engines.every((kind) => rows.containsKey(kind.name))) {
    throw const UpdateFailure(UpdateProblem.originalChanged);
  }
  final verified = <EngineKind, ({WindowsPath path, String version})>{};
  Future<void> visit(int index) async {
    if (signal.isCancelled) throw const UpdateFailure(UpdateProblem.cancelled);
    if (index == component.engines.length) {
      final versions = verified.values.map((member) => member.version).toList();
      if (component == UpdateComponent.ffmpeg &&
          versions.isNotEmpty &&
          (versions.length != 2 ||
              compareStableVersions(versions.first, versions.last) != 0)) {
        throw const UpdateFailure(UpdateProblem.originalChanged);
      }
      for (final entry in verified.entries) {
        final status = await engines.inspectEngine(
          entry.key,
          InfrastructureSettings({
            InfrastructurePath.values.byName(entry.key.name): entry.value.path,
          }),
          cancellation: signal,
        );
        if (signal.isCancelled) {
          throw const UpdateFailure(UpdateProblem.cancelled);
        }
        if (status.state != EngineState.available ||
            status.version != entry.value.version) {
          throw const UpdateFailure(UpdateProblem.originalChanged);
        }
      }
      return apply();
    }
    final kind = component.engines[index];
    final member = rows[kind.name] as Map<String, dynamic>?;
    if (member == null) return visit(index + 1);
    final expected = member['stamp'];
    final version = member['version'];
    if (expected is! Map || version is! String) {
      throw const UpdateFailure(UpdateProblem.originalChanged);
    }
    final path = WindowsPath.parse(member['path'] as String, localOnly: true);
    final root = WindowsPath.parse(
      p.windows.dirname(path.value),
      localOnly: true,
    );
    if (!await File(path.value).exists()) {
      throw const UpdateFailure(UpdateProblem.originalChanged);
    }
    return withPinnedUpdateDirectory(root, (directory) async {
      await directory.withFile(p.windows.basename(path.value), (actual) async {
        if (directory.physicalKey != member['parent'] ||
            artifactStampJson(
              actual,
            ).entries.any((entry) => expected[entry.key] != entry.value)) {
          throw const UpdateFailure(UpdateProblem.originalChanged);
        }
        verified[kind] = (path: path, version: version);
        await visit(index + 1);
      });
    });
  }

  await visit(0);
}
