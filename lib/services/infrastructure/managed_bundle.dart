import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../domain/execution/execution.dart';
import '../execution/windows_publication.dart';
import 'official_releases.dart';

WindowsPath managedRoot(String database) => WindowsPath.parse(
  p.windows.join(p.windows.dirname(database), 'managed-engines'),
  localOnly: true,
);

Future<T> withEngineActivity<T>(
  String database,
  Future<T> Function() action, {
  bool updating = false,
}) async {
  RandomAccessFile? lock;
  try {
    try {
      final path = p.windows.join(
        p.windows.dirname(database),
        'execution.lock',
      );
      lock = await File(path).open(mode: FileMode.append);
      await lock.lock(updating ? FileLock.exclusive : FileLock.shared, 1, 2);
    } on FileSystemException {
      throw const ExecutionFailure(ExecutionIssue.busy);
    }
    return await action();
  } finally {
    await lock?.close();
  }
}

final class ManagedBundle {
  ManagedBundle(
    this.version,
    this.directory,
    this.physicalKey,
    this.releaseDigest,
    this.files,
  );
  final String version;
  final String directory;
  final String physicalKey;
  final String releaseDigest;
  final Map<EngineKind, ArtifactStamp> files;

  String encode() => jsonEncode({
    'version': version,
    'directory': directory,
    'identity': physicalKey,
    'releaseDigest': releaseDigest,
    'files': {
      for (final file in files.entries)
        file.key.name: artifactStampJson(file.value),
    },
  });

  factory ManagedBundle.decode(UpdateComponent component, String raw) {
    try {
      final doc = jsonDecode(raw) as Map<String, dynamic>;
      final directory = doc['directory'] as String;
      final version = doc['version'] as String;
      final identity = doc['identity'] as String;
      final digest = doc['releaseDigest'] as String;
      final hash = RegExp(r'^[a-f0-9]{64}$');
      final id = RegExp(r'^file-id:[a-f0-9]{48}$');
      if (!RegExp(r'^bundle-[A-Za-z0-9]{4,20}$').hasMatch(directory) ||
          compareStableVersions(version, version) == null ||
          !id.hasMatch(identity) ||
          !hash.hasMatch(digest)) {
        throw const FormatException();
      }
      final files = doc['files'] as Map<String, dynamic>;
      if (files.length != component.engines.length || files.isEmpty) {
        throw const FormatException();
      }
      return ManagedBundle(version, directory, identity, digest, {
        for (final kind in component.engines)
          kind: _stamp(files[kind.name] as Map<String, dynamic>, id, hash),
      });
    } catch (_) {
      throw const UpdateFailure(UpdateProblem.integrity);
    }
  }

  static ArtifactStamp _stamp(
    Map<String, dynamic> raw,
    RegExp id,
    RegExp hash,
  ) {
    final stamp = (
      physicalKey: raw['physicalKey'] as String,
      sha256: raw['sha256'] as String,
      bytes: raw['bytes'] as int,
      modifiedMicros: raw['modifiedMicros'] as int,
    );
    if (!id.hasMatch(stamp.physicalKey) ||
        !hash.hasMatch(stamp.sha256) ||
        stamp.bytes <= 0 ||
        stamp.bytes > 192 * 1024 * 1024) {
      throw const FormatException();
    }
    return stamp;
  }

  WindowsPath location(WindowsPath root) =>
      WindowsPath.parse(p.windows.join(root.value, directory), localOnly: true);

  WindowsPath executable(WindowsPath root, EngineKind engine) =>
      WindowsPath.parse(
        p.windows.join(location(root).value, engine.executable),
        localOnly: true,
      );

  Future<T> withVerified<T>(
    WindowsPath root,
    Future<T> Function(UpdateDirectory) action,
  ) => withPinnedUpdateDirectory(location(root), (directory) {
    if (directory.physicalKey != physicalKey) {
      throw const UpdateFailure(UpdateProblem.integrity);
    }
    final remaining = files.entries.toList();
    Future<T> verifyAt(int i) {
      if (i == remaining.length) return action(directory);
      final entry = remaining[i];
      return directory.withFile(entry.key.executable, (stamp) {
        if (stamp != entry.value) {
          throw const UpdateFailure(UpdateProblem.integrity);
        }
        return verifyAt(i + 1);
      });
    }

    return verifyAt(0);
  });
}

Future<InfrastructureSettings> verifyManagedSettings(
  String database,
  InfrastructureSettings manual,
  Map<UpdateComponent, String> selected,
) async {
  if (selected.isEmpty) return manual;
  if (!Platform.isWindows) {
    throw const UpdateFailure(UpdateProblem.incompatible);
  }
  final root = managedRoot(database);
  final paths = Map<InfrastructurePath, WindowsPath>.of(manual.paths);
  final managed = <EngineKind>{};
  for (final selection in selected.entries) {
    final bundle = ManagedBundle.decode(selection.key, selection.value);
    for (final kind in bundle.files.keys) {
      managed.add(kind);
      paths[InfrastructurePath.values.byName(kind.name)] = bundle.executable(
        root,
        kind,
      );
    }
  }
  return InfrastructureSettings(paths, managed);
}
