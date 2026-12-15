import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../data/sqlite/sqlite_managed_updates.dart';
import '../execution/windows_publication.dart';
import 'managed_bundle.dart';

/// Chamado com a trava da fila. O byte dos motores protege contra processos
/// que ainda possam estar com a pasta aberta durante o encerramento.
Future<void> recoverManagedUpdateStaging(SqliteManagedUpdates store) =>
    withEngineActivity(store.path, () async {
      await store.finishInterrupted();
      final intents = await store.interruptedStaging();
      if (intents.isEmpty) return;
      final root = managedRoot(store.path);
      if (!await Directory(root.value).exists()) return;
      await withPinnedUpdateDirectory(root, (_) async {
        for (final item in intents) {
          try {
            final proof = jsonDecode(item.proof) as Map<String, dynamic>;
            final name = proof['directory'] as String;
            final identity = proof['identity'] as String;
            if (!RegExp(r'^(bundle|check)-[A-Za-z0-9]{4,20}$').hasMatch(name)) {
              continue;
            }
            final path = WindowsPath.parse(
              p.windows.join(root.value, name),
              localOnly: true,
            );
            final removed = <MapEntry<String, String>>[];
            if (await Directory(path.value).exists()) {
              await withPinnedUpdateDirectory(path, (directory) async {
                if (directory.physicalKey != identity) return;
                for (final file in item.files.entries) {
                  if (removeRegisteredLocalFile(
                    directory.file(file.key),
                    file.value,
                  )) {
                    removed.add(file);
                  }
                }
              });
              if (item.interrupted && removed.length == item.files.length) {
                removeRegisteredEmptyDirectory(path, identity);
              }
            }
            for (final file in removed) {
              await store.forgetStagingFile(item.id, file.key, file.value);
            }
          } catch (_) {
            // A discrepância mantém a pasta e seu registro para nova inspeção.
          }
        }
      });
    }, updating: true);
