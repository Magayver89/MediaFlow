import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import 'windows_planning_paths.dart';

/// O consumidor deve confirmar novamente a identidade antes de publicar.
Future<ArtifactStamp?> observeArtifact(WindowsPath path) async {
  final file = File(path.value);
  if (await FileSystemEntity.type(path.value, followLinks: false) !=
      FileSystemEntityType.file) {
    return null;
  }
  final before = await file.stat();
  if (before.type != FileSystemEntityType.file) return null;
  final key = await physicalFileIdentity(path);
  final hash = await sha256.bind(file.openRead()).single;
  final after = await file.stat();
  if (after.type != FileSystemEntityType.file ||
      before.size != after.size ||
      before.modified != after.modified ||
      key != await physicalFileIdentity(path) ||
      await FileSystemEntity.type(path.value, followLinks: false) !=
          FileSystemEntityType.file) {
    return null;
  }
  return (
    physicalKey: key,
    sha256: hash.toString(),
    bytes: after.size,
    modifiedMicros: after.modified.microsecondsSinceEpoch,
  );
}
