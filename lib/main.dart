import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/mediaflow_app.dart';
import 'core/windows_path.dart';
import 'data/sqlite/sqlite_infrastructure_settings.dart';
import 'services/execution/windows_publication.dart';
import 'services/infrastructure/application_updates.dart';
import 'services/infrastructure/official_releases.dart';
import 'services/process/windows_process_runner.dart';

RandomAccessFile? _profileLease;

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (arguments.contains('--mediaflow-update-health')) {
    await _applicationHealth(arguments);
    return;
  }
  if (Platform.isWindows) {
    ApplicationUpdates? updates;
    try {
      final location = SqliteInfrastructureSettings.windows().location;
      updates = ApplicationUpdates(
        location,
        const OfficialReleases(),
        WindowsProcessRunner(),
      );
      final startup = await updates.boot();
      if (startup.delegated) exit(0);
      _profileLease = startup.lease;
      if (_profileLease == null) throw StateError('Perfil indisponível');
    } catch (_) {
      runApp(MaterialApp(home: _UpdateRecovery(updates)));
      return;
    }
  }
  if (arguments.length == 2 &&
      arguments.first == '--mediaflow-launch-ack' &&
      RegExp(r'^[a-f0-9]{48}$').hasMatch(arguments.last)) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      stdout.writeln('MEDIAFLOW_STARTED ${arguments.last}');
      await stdout.flush();
    });
  }
  runApp(const ProviderScope(child: MediaFlowApp()));
}

class _UpdateRecovery extends StatefulWidget {
  const _UpdateRecovery(this.updates);
  final ApplicationUpdates? updates;

  @override
  State<_UpdateRecovery> createState() => _UpdateRecoveryState();
}

class _UpdateRecoveryState extends State<_UpdateRecovery> {
  String message =
      'O perfil aguarda recuperação ou o encerramento de outra instância.';
  bool restoring = false;

  Future<void> _restore() async {
    setState(() => restoring = true);
    try {
      await widget.updates!.restoreFromRecovery();
      if (mounted) {
        setState(
          () => message =
              'Versão anterior restaurada. Feche esta janela e abra o MediaFlow.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => message =
              'Não foi possível comprovar uma restauração segura. Os arquivos foram preservados.',
        );
      }
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message),
            if (widget.updates != null)
              FilledButton(
                onPressed: restoring ? null : _restore,
                child: const Text('Restaurar versão anterior'),
              ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _applicationHealth(List<String> arguments) async {
  if (arguments.length != 2 ||
      arguments.first != '--mediaflow-update-health' ||
      !RegExp(r'^[a-f0-9]{48}$').hasMatch(arguments.last)) {
    exit(2);
  }
  WindowsPath? scratch;
  String? directoryIdentity;
  String? databaseIdentity;
  try {
    final temp = await Directory.systemTemp.createTemp('mediaflow-health-');
    scratch = WindowsPath.parse(temp.path, localOnly: true);
    final schema = await withPinnedUpdateDirectory(scratch, (folder) async {
      directoryIdentity = folder.physicalKey;
      final database = folder.file('health.db');
      await writeNewLocalFile(
        database,
        const Stream<List<int>>.empty(),
        register: (identity) async {
          databaseIdentity = identity;
        },
      );
      final settings = SqliteInfrastructureSettings(database.value);
      final state = await settings.initialize();
      if (state.problem != null) throw StateError('SQLite indisponível');
      await settings.loadQueueLimits();
      return applicationDatabaseSchema(settings.location);
    });
    final logo = await rootBundle.load('assets/logos/mediaflow.svg');
    final info = await const MethodChannel(
      'mediaflow/windows_paths',
    ).invokeMapMethod<String, String>('buildInformation');
    final version = info?['version']?.split('+').first;
    if (logo.lengthInBytes == 0 ||
        info?['architecture'] != 'x64' ||
        version == null) {
      exitCode = 3;
    }
    if (exitCode == 0) {
      stdout.writeln('MEDIAFLOW_HEALTH ${arguments.last} $version $schema');
      await stdout.flush();
    }
  } catch (_) {
    exitCode = 3;
  } finally {
    if (scratch != null && directoryIdentity != null) {
      try {
        final folder = scratch;
        final identity = directoryIdentity!;
        await withPinnedUpdateDirectory(folder, (guarded) async {
          if (guarded.physicalKey != identity) return;
          if (databaseIdentity case final proof?) {
            removeRegisteredLocalFile(guarded.file('health.db'), proof);
          }
        });
        removeRegisteredEmptyDirectory(folder, identity);
      } catch (_) {
        exitCode = 3;
      }
    }
  }
  exit(exitCode);
}
