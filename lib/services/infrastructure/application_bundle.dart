import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../engines/windows_engine_files.dart';
import '../engines/engine_manager.dart';
import '../execution/windows_publication.dart';
import 'official_releases.dart';

const applicationManifestName = 'mediaflow-update.json';
const _integrity = UpdateFailure(UpdateProblem.integrity);

typedef ApplicationFile = ({int bytes, String sha256});

final class ApplicationManifest {
  ApplicationManifest._(
    this.version,
    this.schema,
    this.files,
    this.compatibleSourceSchemas,
  );
  final String version;
  final int schema;
  final Map<String, ApplicationFile> files;
  final Set<int> compatibleSourceSchemas;

  factory ApplicationManifest.parse(List<int> bytes) {
    try {
      if (bytes.isEmpty || bytes.length > 256 * 1024) throw _integrity;
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final version = json['version'] as String;
      final schema = json['schema'] as int;
      if (json['project'] != UpdateComponent.mediaFlow.repository ||
          json['format'] != 1 ||
          json['architecture'] != 'windows-x64' ||
          !RegExp(r'^\d{1,5}\.\d{1,5}\.\d{1,5}$').hasMatch(version) ||
          schema <= 0) {
        throw _integrity;
      }
      final declaredSources = json.containsKey('compatibleSourceSchemas')
          ? json['compatibleSourceSchemas'] as List
          : const <int>[];
      final compatibleSourceSchemas = <int>{};
      for (final source in declaredSources) {
        if (source is! int ||
            source <= 0 ||
            source >= schema ||
            !compatibleSourceSchemas.add(source)) {
          throw _integrity;
        }
      }
      final entries = json['files'] as List;
      if (entries.length > 900) throw _integrity;
      final files = <String, ApplicationFile>{};
      final canonical = <String>{};
      var total = 0;
      for (final raw in entries) {
        final entry = raw as Map<String, dynamic>;
        final name = entry['path'] as String;
        final size = entry['bytes'] as int;
        final hash = entry['sha256'] as String;
        final parts = name.split('/');
        if (name.length > 180 ||
            parts.length > 12 ||
            name == applicationManifestName ||
            parts.any(
              (part) =>
                  part.isEmpty ||
                  part == '.' ||
                  part == '..' ||
                  !RegExp(r'^[A-Za-z0-9_.+-]+$').hasMatch(part),
            ) ||
            !canonical.add(name.toLowerCase()) ||
            size <= 0 ||
            size > 192 * 1024 * 1024 ||
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
          throw _integrity;
        }
        WindowsPath.parse('C:\\${parts.join('\\')}', localOnly: true);
        if (RegExp(
              r'\.(exe|msi|cmd|bat|ps1|com|scr|vbs)$',
              caseSensitive: false,
            ).hasMatch(name) &&
            !{'MediaFlow.exe', 'MediaFlowProcessHost.exe'}.contains(name)) {
          throw _integrity;
        }
        total += size;
        if (total > 512 * 1024 * 1024) throw _integrity;
        files[name] = (bytes: size, sha256: hash);
      }
      if (!files.keys.toSet().containsAll({
            'MediaFlow.exe',
            'MediaFlowProcessHost.exe',
            'flutter_windows.dll',
            'sqlite3.dll',
            'data/app.so',
            'data/icudtl.dat',
            'data/flutter_assets/AssetManifest.bin',
          }) ||
          files.keys.any(
            (name) => prefixes(
              name,
            ).any((folder) => canonical.contains(folder.toLowerCase())),
          )) {
        throw _integrity;
      }
      return ApplicationManifest._(
        version,
        schema,
        Map.unmodifiable(files),
        Set.unmodifiable(compatibleSourceSchemas),
      );
    } on UpdateFailure {
      rethrow;
    } catch (_) {
      throw _integrity;
    }
  }

  static Iterable<String> prefixes(String name) sync* {
    final parts = name.split('/');
    for (var count = 1; count < parts.length; count++) {
      yield parts.take(count).join('/');
    }
  }
}

typedef ApplicationBundle = ({
  String directory,
  String identity,
  String manifestSha256,
});

/// A atestação do manifesto vem do digest do ZIP publicado no release oficial.
/// Na inicialização, o diário armazena o digest lido durante essa preparação.
Future<T> withApplicationBundle<T>(
  WindowsPath versions,
  ApplicationBundle bundle,
  Future<T> Function(WindowsPath executable, ApplicationManifest manifest)
  action,
) async {
  if (!RegExp(r'^app-[A-Za-z0-9]{4,24}$').hasMatch(bundle.directory)) {
    throw _integrity;
  }
  final root = WindowsPath.parse(
    p.windows.join(versions.value, bundle.directory),
    localOnly: true,
  );
  return withPinnedUpdateDirectory(root, (directory) async {
    if (directory.physicalKey != bundle.identity) throw _integrity;
    return directory.withFile(applicationManifestName, (stamp) async {
      if (stamp.sha256 != bundle.manifestSha256 || stamp.bytes > 256 * 1024) {
        throw _integrity;
      }
      final manifest = ApplicationManifest.parse(
        await File(directory.file(applicationManifestName).value).readAsBytes(),
      );
      final expectedDirectories = manifest.files.keys
          .expand(ApplicationManifest.prefixes)
          .toSet();
      final observedFiles = <String>{};
      final observedDirectories = <String>{};
      await for (final item in Directory(
        root.value,
      ).list(recursive: true, followLinks: false)) {
        final relative = p.windows
            .relative(item.path, from: root.value)
            .replaceAll(r'\', '/');
        if (item is Directory && expectedDirectories.contains(relative)) {
          observedDirectories.add(relative);
        } else if (item is File &&
            (relative == applicationManifestName ||
                manifest.files.containsKey(relative))) {
          observedFiles.add(relative);
        } else {
          throw _integrity;
        }
      }
      if (observedFiles.length != manifest.files.length + 1 ||
          observedDirectories.length != expectedDirectories.length) {
        throw _integrity;
      }
      final observed = manifest.files.entries.toList();
      Future<T> verify(int index) async {
        if (index == observed.length) {
          for (final name in ['MediaFlow.exe', 'MediaFlowProcessHost.exe']) {
            final path = directory.file(name);
            final status = await const WindowsEngineFiles().inspect(
              path,
              trustedDirectory: root,
            );
            if (status.state != EngineState.available ||
                status.executable?.identity != path.identity) {
              throw _integrity;
            }
          }
          return action(directory.file('MediaFlow.exe'), manifest);
        }
        final entry = observed[index];
        final path = WindowsPath.parse(
          p.windows.join(root.value, entry.key),
          localOnly: true,
        );
        final parent = WindowsPath.parse(
          p.windows.dirname(path.value),
          localOnly: true,
        );
        return withPinnedUpdateDirectory(
          parent,
          (holder) => holder.withFile(p.windows.basename(path.value), (member) {
            if (member.bytes != entry.value.bytes ||
                member.sha256 != entry.value.sha256) {
              throw _integrity;
            }
            return verify(index + 1);
          }),
        );
      }

      return verify(0);
    });
  });
}

String applicationManifestDigest(List<int> bytes) =>
    sha256.convert(bytes).toString();

Future<ApplicationBundle> preserveInstalledApplication(
  WindowsPath executable,
  WindowsPath versions,
  String version,
  int schema, {
  required Future<void> Function(String, String) registerStage,
  required Future<void> Function(String, String, String, {bool directory})
  registerEntry,
}) async {
  if (p.windows.basename(executable.value).toLowerCase() != 'mediaflow.exe') {
    throw _integrity;
  }
  final installed = WindowsPath.parse(
    p.windows.dirname(executable.value),
    localOnly: true,
  );
  return withPinnedUpdateDirectory(installed, (origin) async {
    final oldManifest = origin.file('SHA256.json');
    if (!await File(oldManifest.value).exists()) {
      throw const UpdateFailure(UpdateProblem.originalChanged);
    }
    final manifest = await origin.withFile('SHA256.json', (statement) async {
      if (statement.bytes > 256 * 1024) throw _integrity;
      final declared =
          jsonDecode(await File(oldManifest.value).readAsString())
              as Map<String, dynamic>;
      if (declared['algorithm'] != 'SHA-256') throw _integrity;
      final files = declared['files'] as List;
      return utf8.encode(
        jsonEncode({
          'format': 1,
          'project': UpdateComponent.mediaFlow.repository,
          'version': version,
          'architecture': 'windows-x64',
          'schema': schema,
          'files': [
            for (final entry in files.cast<Map<String, dynamic>>())
              {...entry, 'sha256': (entry['sha256'] as String).toLowerCase()},
          ],
        }),
      );
    });
    final expected = ApplicationManifest.parse(manifest);
    return withPinnedUpdateDirectory(versions, (base) async {
      final folder = await Directory(base.path.value).createTemp('app-');
      final target = WindowsPath.parse(folder.path, localOnly: true);
      return withPinnedUpdateDirectory(target, (stage) async {
        final folderName = p.windows.basename(target.value);
        await registerStage(folderName, stage.physicalKey);
        for (final directory
            in expected.files.keys
                .expand(ApplicationManifest.prefixes)
                .toSet()) {
          await withPinnedUpdateDirectory(
            WindowsPath.parse(
              p.windows.join(target.value, directory),
              localOnly: true,
            ),
            (child) => registerEntry(
              folderName,
              directory,
              child.physicalKey,
              directory: true,
            ),
            create: true,
          );
        }
        for (final entry in expected.files.entries) {
          final from = WindowsPath.parse(
            p.windows.join(installed.value, entry.key),
            localOnly: true,
          );
          final to = WindowsPath.parse(
            p.windows.join(target.value, entry.key),
            localOnly: true,
          );
          final fromParent = WindowsPath.parse(
            p.windows.dirname(from.value),
            localOnly: true,
          );
          final toParent = WindowsPath.parse(
            p.windows.dirname(to.value),
            localOnly: true,
          );
          await withPinnedUpdateDirectory(
            fromParent,
            (parent) =>
                parent.withFile(p.windows.basename(from.value), (stamp) async {
                  if (stamp.bytes != entry.value.bytes ||
                      stamp.sha256 != entry.value.sha256) {
                    throw _integrity;
                  }
                  await withPinnedUpdateDirectory(
                    toParent,
                    (_) => writeNewLocalFile(
                      to,
                      File(from.value).openRead(),
                      register: (identity) =>
                          registerEntry(folderName, entry.key, identity),
                    ),
                  );
                }),
          );
        }
        await writeNewLocalFile(
          stage.file(applicationManifestName),
          Stream.value(manifest),
          register: (identity) =>
              registerEntry(folderName, applicationManifestName, identity),
        );
        final proof = (
          directory: p.windows.basename(target.value),
          identity: stage.physicalKey,
          manifestSha256: applicationManifestDigest(manifest),
        );
        return withApplicationBundle(versions, proof, (_, _) async => proof);
      });
    }, create: true);
  });
}
