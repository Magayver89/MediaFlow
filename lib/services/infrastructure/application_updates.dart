import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../core/windows_path.dart';
import '../../data/sqlite/schema.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../domain/execution/execution.dart';
import '../execution/windows_publication.dart';
import '../process/process_runner.dart';
import 'application_bundle.dart';
import 'application_update_journal.dart';
import 'managed_bundle.dart';
import 'official_releases.dart';
import 'update_zip.dart';
import 'windows_storage_probe.dart';

const emptyApplicationUpdate = (
  phase: ApplicationUpdatePhase.idle,
  active: null,
  previous: null,
  candidate: null,
  rollback: false,
);

final class ApplicationUpdates {
  ApplicationUpdates(this.database, this.source, this.runner)
    : journal = ApplicationUpdateJournal(database),
      versions = WindowsPath.parse(
        p.windows.join(p.windows.dirname(database), 'application-versions'),
        localOnly: true,
      );
  final String database;
  final ReleaseSource source;
  final ProcessRunner runner;
  final ApplicationUpdateJournal journal;
  final WindowsPath versions;

  String get lockPath =>
      p.windows.join(p.windows.dirname(database), 'execution.lock');

  Future<void> prepareWhileHeld(
    OfficialRelease release,
    String installed,
    ProcessCancellation signal,
    void Function(int, int) progress, {
    WindowsPath? installedExecutable,
  }) => withEngineActivity(database, () async {
    final current = await journal.read() ?? emptyApplicationUpdate;
    if (await journal.pending()) {
      throw const UpdateFailure(UpdateProblem.pending);
    }
    final size = release.size;
    final digest = release.sha256;
    if (release.component != UpdateComponent.mediaFlow ||
        size == null ||
        digest == null) {
      throw const UpdateFailure(UpdateProblem.unavailable);
    }
    if ((compareStableVersions(release.version, installed.split('+').first) ??
            0) <=
        0) {
      throw const UpdateFailure(UpdateProblem.downgrade);
    }
    final schema = await applicationDatabaseSchema(database);
    await journal.change(
      current.phase,
      _withPhase(current, ApplicationUpdatePhase.preparing),
    );
    try {
      await withPinnedUpdateDirectory(versions, (root) async {
        final disk = await const WindowsStorageProbe().inspect(root.path);
        final needsOriginal =
            current.active == null &&
            current.previous == null &&
            installedExecutable != null;
        const expandedLimit = 512 * 1024 * 1024;
        final requiredBytes = size + expandedLimit * (needsOriginal ? 2 : 1);
        if (disk.state != StorageState.writable ||
            (disk.availableBytes ?? 0) < requiredBytes) {
          throw const UpdateFailure(UpdateProblem.space);
        }
      }, create: true);
      final original =
          current.active == null &&
              current.previous == null &&
              installedExecutable != null
          ? await preserveInstalledApplication(
              installedExecutable,
              versions,
              installed.split('+').first,
              schema,
              registerStage: journal.registerStage,
              registerEntry: journal.registerEntry,
            )
          : null;
      final bundle = await withPinnedUpdateDirectory(versions, (root) async {
        final folder = await Directory(root.path.value).createTemp('app-');
        final path = WindowsPath.parse(folder.path, localOnly: true);
        return withPinnedUpdateDirectory(path, (stage) async {
          final stageName = p.windows.basename(path.value);
          final registry = journal;
          await registry.registerStage(stageName, stage.physicalKey);
          Future<void> record(String name, String identity) =>
              registry.registerEntry(stageName, name, identity);
          final package = stage.file('download.bin');
          final header = stage.file('manifest.tmp');
          final archive = File(package.value);
          final origin = source;
          if (origin is OfficialReleases) {
            await origin.downloadRegistered(
              release,
              archive,
              signal,
              progress,
              register: (id) => record('download.bin', id),
            );
          } else {
            await origin.download(release, archive, signal, progress);
            await stage.withFile(
              'download.bin',
              (stamp) => record('download.bin', stamp.physicalKey),
            );
          }
          final candidate = await stage.withFile('download.bin', (stamp) async {
            if (stamp.bytes != size || stamp.sha256 != digest) {
              throw const UpdateFailure(UpdateProblem.integrity);
            }
            final initial = await extractUpdateZip(
              package.value,
              {applicationManifestName: header.value},
              const {},
              manifestOnly: true,
              register: (_, identity) => record('manifest.tmp', identity),
            );
            final parsed = await stage.withFile('manifest.tmp', (
              observed,
            ) async {
              if (observed.physicalKey !=
                      initial[applicationManifestName]?.identity ||
                  observed.sha256 != initial[applicationManifestName]?.sha256 ||
                  observed.bytes > 256 * 1024) {
                throw const UpdateFailure(UpdateProblem.integrity);
              }
              return ApplicationManifest.parse(
                await File(header.value).readAsBytes(),
              );
            });
            if (parsed.version != release.version || parsed.schema != schema) {
              throw const UpdateFailure(UpdateProblem.incompatible);
            }
            if (signal.isCancelled) {
              throw const UpdateFailure(UpdateProblem.cancelled);
            }
            for (final directory
                in parsed.files.keys
                    .expand(ApplicationManifest.prefixes)
                    .toSet()) {
              final child = WindowsPath.parse(
                p.windows.join(path.value, directory),
                localOnly: true,
              );
              await withPinnedUpdateDirectory(
                child,
                (member) => registry.registerEntry(
                  stageName,
                  directory,
                  member.physicalKey,
                  directory: true,
                ),
                create: true,
              );
            }
            final dirs = parsed.files.keys
                .expand(ApplicationManifest.prefixes)
                .toSet()
                .toList();
            Future<Map<String, ExtractedMember>> pinDirectories(int index) {
              if (index == dirs.length) {
                return _extractVerifiedArchive(
                  package.value,
                  path,
                  parsed,
                  record,
                );
              }
              final member = WindowsPath.parse(
                p.windows.join(path.value, dirs[index]),
                localOnly: true,
              );
              return withPinnedUpdateDirectory(
                member,
                (_) => pinDirectories(index + 1),
              );
            }

            final members = await pinDirectories(0);
            return (
              bundle: (
                directory: p.windows.basename(path.value),
                identity: stage.physicalKey,
                manifestSha256: members[applicationManifestName]!.sha256,
              ),
              packageIdentity: stamp.physicalKey,
              headerIdentity: initial[applicationManifestName]!.identity,
            );
          });
          if (!removeRegisteredLocalFile(package, candidate.packageIdentity) ||
              !removeRegisteredLocalFile(header, candidate.headerIdentity)) {
            throw const UpdateFailure(UpdateProblem.integrity);
          }
          return withApplicationBundle(versions, candidate.bundle, (
            _,
            manifest,
          ) async {
            if (manifest.schema != schema ||
                manifest.version != release.version) {
              throw const UpdateFailure(UpdateProblem.integrity);
            }
            return candidate.bundle;
          });
        });
      }, create: true);
      if (signal.isCancelled) {
        throw const UpdateFailure(UpdateProblem.cancelled);
      }
      final validated = (
        phase: ApplicationUpdatePhase.validated,
        active: current.active,
        previous: current.previous ?? original,
        candidate: bundle,
        rollback: false,
      );
      await journal.change(ApplicationUpdatePhase.preparing, validated);
      await journal.change(
        ApplicationUpdatePhase.validated,
        _withPhase(validated, ApplicationUpdatePhase.waiting),
      );
      try {
        await journal.forgetStage(bundle.directory);
        if (original != null) await journal.forgetStage(original.directory);
      } catch (_) {
        // Os dois conjuntos referenciados no diário já estão protegidos.
      }
    } catch (_) {
      final observed = await journal.read();
      if (observed?.phase == ApplicationUpdatePhase.preparing ||
          observed?.phase == ApplicationUpdatePhase.validated) {
        await journal.change(
          observed!.phase,
          _withPhase(observed, ApplicationUpdatePhase.recovery),
        );
      }
      await _recoverStaging();
      rethrow;
    }
  }, updating: true);

  Future<void> requestRollbackWhileHeld() =>
      withEngineActivity(database, () async {
        final current = await journal.read();
        final previous = current?.previous;
        if (current == null || previous == null || await journal.pending()) {
          throw const UpdateFailure(UpdateProblem.unavailable);
        }
        final schema = await applicationDatabaseSchema(database);
        await withApplicationBundle(versions, previous, (_, manifest) async {
          if (manifest.schema != schema) {
            throw const UpdateFailure(UpdateProblem.incompatible);
          }
          await journal.change(current.phase, (
            phase: ApplicationUpdatePhase.waiting,
            active: current.active,
            previous: previous,
            candidate: previous,
            rollback: true,
          ));
        });
      }, updating: true);

  Future<void> _finish() async {
    final current = await journal.read();
    if (current == null) return;
    if (current.phase != ApplicationUpdatePhase.waiting) {
      if (await journal.pending()) {
        await journal.change(
          current.phase,
          _withPhase(current, ApplicationUpdatePhase.recovery),
        );
      }
      return;
    }
    final candidate = current.candidate;
    if (candidate == null) throw const UpdateFailure(UpdateProblem.integrity);
    await journal.change(
      ApplicationUpdatePhase.waiting,
      _withPhase(current, ApplicationUpdatePhase.health),
    );
    try {
      final schema = await applicationDatabaseSchema(database);
      if (schema != mediaMigrations.last.version) {
        throw const UpdateFailure(UpdateProblem.incompatible);
      }
      await SqliteAuthorizedQueue(database).assertPublicationsSettled();
      await withApplicationBundle(versions, candidate, (
        executable,
        manifest,
      ) async {
        if (manifest.schema != schema) {
          throw const UpdateFailure(UpdateProblem.incompatible);
        }
        final challenge = _challenge();
        final report = await runner.run(
          ProcessRequest(
            executable: executable,
            workingDirectory: WindowsPath.parse(
              p.windows.dirname(executable.value),
            ),
            arguments: ['--mediaflow-update-health', challenge],
            timeout: const Duration(seconds: 45),
            outputLimit: 4096,
          ),
        );
        if (report.outcome != ProcessOutcome.exited ||
            report.exitCode != 0 ||
            !report.stdout
                .split(RegExp(r'[\r\n]+'))
                .contains(
                  'MEDIAFLOW_HEALTH $challenge ${manifest.version} $schema',
                )) {
          throw const UpdateFailure(UpdateProblem.health);
        }
        await journal.change(ApplicationUpdatePhase.health, (
          phase: current.rollback
              ? ApplicationUpdatePhase.rolledBack
              : ApplicationUpdatePhase.confirmed,
          active: candidate,
          previous: current.active ?? current.previous,
          candidate: null,
          rollback: false,
        ));
      });
    } catch (_) {
      await journal.change(
        ApplicationUpdatePhase.health,
        _withPhase(current, ApplicationUpdatePhase.recovery),
      );
      rethrow;
    }
  }

  /// O mesmo ponto de entrada atende à versão inicial e às versões lado a lado.
  /// Mantém o byte 2 compartilhado até o encerramento de uma janela normal.
  Future<({RandomAccessFile? lease, bool delegated})> boot() async {
    await File(database).parent.create(recursive: true);
    if (await journal.pending() ||
        (await journal.read())?.phase == ApplicationUpdatePhase.recovery) {
      await completePending();
    }
    final lease = await File(lockPath).open(mode: FileMode.append);
    var retain = false;
    try {
      await lease.lock(FileLock.shared, 2, 3);
      if (await journal.pending()) {
        throw const ExecutionFailure(ExecutionIssue.busy);
      }
      final selected = (await journal.read())?.active;
      if (selected != null) {
        final delegated = await withApplicationBundle(versions, selected, (
          executable,
          manifest,
        ) async {
          if (manifest.schema != await applicationDatabaseSchema(database)) {
            throw const UpdateFailure(UpdateProblem.incompatible);
          }
          final thisApp = WindowsPath.parse(
            Platform.resolvedExecutable,
            localOnly: true,
          );
          if (thisApp.identity == executable.identity) return false;
          final challenge = _challenge();
          final process = await Process.start(
            executable.value,
            ['--mediaflow-launch-ack', challenge],
            workingDirectory: p.windows.dirname(executable.value),
            mode: ProcessStartMode.detachedWithStdio,
            runInShell: false,
          );
          try {
            await process.stdin.close();
            final errors = process.stderr.listen((_) {});
            try {
              var bytes = 0;
              await process.stdout
                  .takeWhile((chunk) {
                    bytes += chunk.length;
                    return bytes <= 4096;
                  })
                  .transform(utf8.decoder)
                  .transform(const LineSplitter())
                  .firstWhere((line) => line == 'MEDIAFLOW_STARTED $challenge')
                  .timeout(const Duration(seconds: 30));
            } finally {
              await errors.cancel();
            }
          } catch (_) {
            process.kill();
            throw const UpdateFailure(UpdateProblem.health);
          }
          return true;
        });
        if (delegated) return (lease: null, delegated: true);
      }
      retain = true;
      return (lease: lease, delegated: false);
    } finally {
      if (!retain) await lease.close();
    }
  }

  Future<void> completePending() async {
    final lock = await File(lockPath).open(mode: FileMode.append);
    try {
      // A seleção só muda depois que fila, motores e janelas liberam o perfil.
      await lock.lock(FileLock.exclusive, 0, 3);
      try {
        await _finish();
      } on UpdateFailure {
        // A seleção anterior é conferida novamente no ponto de entrada.
      } on ExecutionFailure catch (error) {
        if (error.issue != ExecutionIssue.uncertain) rethrow;
      }
      await _recoverStaging();
    } finally {
      await lock.close();
    }
  }

  Future<void> _recoverStaging() async {
    final observed = await journal.read();
    if (observed == null ||
        await journal.pending() ||
        !await Directory(versions.value).exists()) {
      return;
    }
    final protected = {
      observed.active?.directory,
      observed.previous?.directory,
      observed.candidate?.directory,
    };
    await withPinnedUpdateDirectory(versions, (_) async {
      for (final stage in await journal.unfinishedStaging()) {
        if (protected.contains(stage.folder) ||
            !RegExp(r'^app-[A-Za-z0-9]{4,24}$').hasMatch(stage.folder)) {
          continue;
        }
        final root = WindowsPath.parse(
          p.windows.join(versions.value, stage.folder),
          localOnly: true,
        );
        try {
          if (!await Directory(root.value).exists()) continue;
          await withPinnedUpdateDirectory(root, (folder) async {
            if (folder.physicalKey != stage.identity) return;
            for (final entry in stage.entries) {
              if (entry.name
                  .split('/')
                  .any(
                    (part) =>
                        part == '.' ||
                        part == '..' ||
                        !RegExp(r'^[A-Za-z0-9_.+-]+$').hasMatch(part),
                  )) {
                continue;
              }
              final file = WindowsPath.parse(
                p.windows.join(root.value, entry.name),
                localOnly: true,
              );
              final parent = WindowsPath.parse(
                p.windows.dirname(file.value),
                localOnly: true,
              );
              if (!await Directory(parent.value).exists()) continue;
              await withPinnedUpdateDirectory(parent, (_) async {
                if (entry.directory) {
                  removeRegisteredEmptyDirectory(file, entry.identity);
                } else {
                  removeRegisteredLocalFile(file, entry.identity);
                }
              });
            }
          });
          if (removeRegisteredEmptyDirectory(root, stage.identity)) {
            await journal.forgetStage(stage.folder);
          }
        } catch (_) {
          // A prova incompleta deixa o diretório registrado para nova inspeção.
        }
      }
    });
  }

  Future<void> restoreFromRecovery() async {
    final lock = await File(lockPath).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive, 0, 1);
      await SqliteAuthorizedQueue(database).assertPublicationsSettled();
      await requestRollbackWhileHeld();
    } finally {
      await lock.close();
    }
    await completePending();
    if ((await journal.read())?.phase != ApplicationUpdatePhase.rolledBack) {
      throw const UpdateFailure(UpdateProblem.health);
    }
  }

  static String _challenge() {
    final random = Random.secure();
    return List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  static ApplicationUpdateRecord _withPhase(
    ApplicationUpdateRecord current,
    ApplicationUpdatePhase phase,
  ) => (
    phase: phase,
    active: current.active,
    previous: current.previous,
    candidate: current.candidate,
    rollback: current.rollback,
  );
}

Future<Map<String, ExtractedMember>> _extractVerifiedArchive(
  String path,
  WindowsPath folder,
  ApplicationManifest manifest,
  Future<void> Function(String, String) register,
) => extractUpdateZip(
  path,
  {
    applicationManifestName: p.windows.join(
      folder.value,
      applicationManifestName,
    ),
    for (final name in manifest.files.keys)
      name: p.windows.join(folder.value, name),
  },
  const {},
  exactFiles: true,
  register: register,
);

Future<int> applicationDatabaseSchema(String database) => Isolate.run(() {
  if (!File(database).existsSync()) {
    throw const UpdateFailure(UpdateProblem.incompatible);
  }
  final db = sqlite3.open(database, mode: OpenMode.readOnly);
  try {
    final schema = db.select('PRAGMA user_version').single.values.single as int;
    if (db.select('PRAGMA application_id').single.values.single != 0x4d464c57 ||
        schema <= 0 ||
        schema > mediaMigrations.last.version ||
        db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
        db.select('PRAGMA foreign_key_check').isNotEmpty) {
      throw const UpdateFailure(UpdateProblem.incompatible);
    }
    final history = db.select(
      'SELECT version,name FROM schema_migrations ORDER BY version',
    );
    if (history.length != schema ||
        history.indexed.any(
          (entry) =>
              entry.$2['version'] != mediaMigrations[entry.$1].version ||
              entry.$2['name'] != mediaMigrations[entry.$1].name,
        )) {
      throw const UpdateFailure(UpdateProblem.incompatible);
    }
    return schema;
  } finally {
    db.close();
  }
});
