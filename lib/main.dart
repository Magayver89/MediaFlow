import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'core/database_startup.dart';
import 'core/desktop_preferences.dart';
import 'core/mediaflow_app.dart';
import 'core/windows_path.dart';
import 'data/sqlite/sqlite_infrastructure_settings.dart';
import 'services/execution/windows_publication.dart';
import 'services/infrastructure/application_update_journal.dart';
import 'services/infrastructure/application_updates.dart';
import 'services/infrastructure/official_releases.dart';
import 'services/process/windows_process_runner.dart';

RandomAccessFile? _profileLease;
ProfileDatabaseLease? _databaseLease;

void _retainProfile(
  RandomAccessFile lease,
  ProfileDatabaseLease? databaseLease,
) {
  if (_profileLease != null || _databaseLease != null) {
    throw StateError('Perfil já aberto');
  }
  _profileLease = lease;
  _databaseLease = databaseLease;
}

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (arguments.contains('--mediaflow-update-health')) {
    await _applicationHealth(arguments);
    return;
  }
  String? databasePath;
  var firstRun = false;
  if (Platform.isWindows) {
    ApplicationUpdates? updates;
    try {
      final location = SqliteInfrastructureSettings.windows().location;
      updates = ApplicationUpdates(
        location,
        const OfficialReleases(),
        WindowsProcessRunner(),
      );
      if (arguments.contains('--mediaflow-update-start')) {
        await _operationalStartup(updates, arguments);
        return;
      }
      if (arguments.contains('--mediaflow-update-migrate')) {
        await _migrationStartup(updates, arguments);
        return;
      }
      final existingProfile =
          await File(location).exists() ||
          await File(updates.journal.path).exists() ||
          await File(
            p.windows.join(
              p.windows.dirname(p.windows.dirname(location)),
              'appearance.txt',
            ),
          ).exists();
      final startup = await updates.boot();
      if (startup.delegated) exit(0);
      final lease = startup.lease;
      if (lease == null) throw StateError('Perfil indisponível');
      _retainProfile(lease, startup.databaseLease);
      databasePath = startup.databasePath;
      firstRun = !existingProfile && databasePath == location;
    } catch (_) {
      var message = UpdateRecovery.profileBusyMessage;
      try {
        if ((await updates?.journal.read())?.phase ==
            ApplicationUpdatePhase.openingFailed) {
          message = UpdateRecovery.openingFailedMessage;
        }
      } catch (_) {
        // Uma falha no diário mantém a recuperação disponível sem expor dados.
      }
      runApp(
        ProviderScope(
          child: MediaFlowApp(home: UpdateRecovery(updates, message)),
        ),
      );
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
  runApp(
    _profileApp(
      databasePath,
      desktopEnabled: databasePath != null,
      firstRun: firstRun,
    ),
  );
}

ProviderScope _profileApp(
  String? databasePath, {
  Key? key,
  required bool desktopEnabled,
  bool firstRun = false,
}) => ProviderScope(
  key: key,
  overrides: [
    desktopSessionEnabledProvider.overrideWithValue(desktopEnabled),
    if (databasePath != null)
      infrastructureSettingsProvider.overrideWithValue(
        SqliteInfrastructureSettings(databasePath),
      ),
  ],
  child: MediaFlowApp(firstRun: firstRun),
);

Future<void> _migrationStartup(
  ApplicationUpdates updates,
  List<String> arguments,
) async {
  if (arguments.length != 2 ||
      arguments.first != '--mediaflow-update-migrate') {
    exit(2);
  }
  try {
    final info = await const MethodChannel(
      'mediaflow/windows_paths',
    ).invokeMapMethod<String, String>('buildInformation');
    final version = info?['version']?.split('+').first;
    if (info?['architecture'] != 'x64' || version == null) exit(3);
    final challenge = arguments.last;
    final schema = await updates.migrateCandidate(challenge, version);
    stdout.writeln(migrationProof(challenge, version, schema));
    await stdout.flush();
  } catch (_) {
    exit(3);
  }
  exit(0);
}

Future<void> _operationalStartup(
  ApplicationUpdates updates,
  List<String> arguments,
) async {
  if (arguments.length != 2 || arguments.first != '--mediaflow-update-start') {
    exit(2);
  }
  final challenge = arguments.last;
  OperationalStartup? startup;
  final ready = ValueNotifier(false);
  final oldErrorHandler = FlutterError.onError;
  var startupError = false;
  try {
    startup = await updates.beginOperationalStartup(challenge);
    final activation = startup.activation;
    final databasePath = startup.databasePath;
    final info = await const MethodChannel(
      'mediaflow/windows_paths',
    ).invokeMapMethod<String, String>('buildInformation');
    final logo = await rootBundle.load('assets/logos/mediaflow.svg');
    if (info?['architecture'] != 'x64' ||
        info?['version']?.split('+').first != activation.version ||
        logo.lengthInBytes == 0) {
      throw const UpdateFailure(UpdateProblem.incompatible);
    }
    FlutterError.onError = (details) {
      startupError = true;
      oldErrorHandler?.call(details);
    };
    runApp(
      ValueListenableBuilder<bool>(
        valueListenable: ready,
        builder: (context, allowed, _) => ExcludeFocus(
          excluding: !allowed,
          child: ExcludeSemantics(
            excluding: !allowed,
            child: AbsorbPointer(
              absorbing: !allowed,
              child: _profileApp(
                databasePath,
                key: ValueKey(allowed),
                desktopEnabled: allowed,
              ),
            ),
          ),
        ),
      ),
    );
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 20),
    );
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized.timeout(
      const Duration(seconds: 5),
    );
    if (startupError) throw const UpdateFailure(UpdateProblem.health);
    stdout.writeln(
      operationalProof(challenge, activation.version, activation.schema),
    );
    await stdout.flush();
    await updates.waitForOperationalCommit(startup);
    _retainProfile(startup.lease, startup.databaseLease);
    ready.value = true;
  } catch (_) {
    await startup?.databaseLease?.close();
    await startup?.lease.close();
    exit(3);
  } finally {
    FlutterError.onError = oldErrorHandler;
  }
}

class UpdateRecovery extends StatefulWidget {
  const UpdateRecovery(this.updates, this.message, {super.key});
  static const profileBusyMessage =
      'O perfil aguarda recuperação ou o encerramento de outra instância.';
  static const openingFailedMessage =
      'A candidata não confirmou a abertura. A fila está bloqueada e os conjuntos foram preservados.';
  final ApplicationUpdates? updates;
  final String message;

  @override
  State<UpdateRecovery> createState() => _UpdateRecoveryState();
}

class _UpdateRecoveryState extends State<UpdateRecovery> {
  late String message = widget.message;
  bool restoring = false;

  Future<void> _restore() async {
    setState(() => restoring = true);
    try {
      await widget.updates!.restoreFromRecovery();
      if (mounted) {
        setState(
          () => message =
              'Restauração preparada. Feche esta janela e abra o MediaFlow para verificar a versão anterior.',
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
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.secondary,
                  foregroundColor: Theme.of(context).colorScheme.onSecondary,
                ),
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
