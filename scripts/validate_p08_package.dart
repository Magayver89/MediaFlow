import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/data/sqlite/schema.dart';
import 'package:mediaflow/services/infrastructure/application_bundle.dart';
import 'package:mediaflow/services/infrastructure/update_zip.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    throw ArgumentError('Informe o caminho do ZIP Release.');
  }
  final archive = p.absolute(arguments.single);
  final staging = await Directory.systemTemp.createTemp('mediaflow-p08-');
  try {
    final header = p.join(staging.path, 'header');
    final preliminary = await extractUpdateZip(
      archive,
      {applicationManifestName: header},
      const {},
      manifestOnly: true,
    );
    final manifest = ApplicationManifest.parse(
      await File(header).readAsBytes(),
    );
    if (manifest.version != '1.0.0' ||
        manifest.schema != mediaMigrations.last.version ||
        manifest.compatibleSourceSchemas.isNotEmpty) {
      throw StateError('Versão ou esquema divergente.');
    }
    final targets = <String, String>{};
    for (final entry in [...manifest.files.keys, applicationManifestName]) {
      final target = File(
        p.joinAll([staging.path, 'files', ...entry.split('/')]),
      );
      await target.parent.create(recursive: true);
      targets[entry] = target.path;
    }
    final extracted = await extractUpdateZip(
      archive,
      targets,
      const {},
      exactFiles: true,
    );
    if (extracted[applicationManifestName]?.sha256 !=
        preliminary[applicationManifestName]?.sha256) {
      throw StateError('Manifesto alterado entre leituras.');
    }
    for (final MapEntry(key: key, value: expectation)
        in manifest.files.entries) {
      if (extracted[key]?.sha256 != expectation.sha256 ||
          await File(targets[key]!).length() != expectation.bytes) {
        throw StateError('Arquivo com tamanho ou digest divergente.');
      }
    }
    final original =
        jsonDecode(await File(targets['SHA256.json']!).readAsString())
            as Map<String, dynamic>;
    final originalEntries = original['files'] as List;
    final originalPaths = <String>{};
    if (original['algorithm'] != 'SHA-256' ||
        originalEntries.length != manifest.files.length - 1) {
      throw StateError('Inventário da instalação original incompatível.');
    }
    for (final raw in originalEntries) {
      final entry = raw as Map<String, dynamic>;
      final name = entry['path'] as String;
      final expected = manifest.files[name];
      if (name == 'SHA256.json' ||
          !originalPaths.add(name) ||
          expected?.bytes != entry['bytes'] ||
          expected?.sha256 != (entry['sha256'] as String).toLowerCase()) {
        throw StateError('Inventário da instalação original divergente.');
      }
    }
    final digest = await sha256.bind(File(archive).openRead()).first;
    stdout.writeln('ZIP SHA-256 $digest');
    stdout.writeln('${extracted.length} arquivos validados pelo atualizador.');
  } finally {
    await staging.delete(recursive: true);
  }
}
