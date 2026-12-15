import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../core/windows_path.dart';
import '../../data/sqlite/schema.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../domain/execution/execution.dart';
import '../execution/windows_publication.dart';
import '../process/process_runner.dart';
import 'application_bundle.dart';
import 'application_database_evolution.dart';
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

typedef OperationalLauncher =
    Future<void> Function(
      WindowsPath executable,
      String challenge,
      String version,
      int schema,
    );

typedef OperationalStartup = ({
  RandomAccessFile lease,
  ApplicationBundle candidate,
  ApplicationActivation activation,
  String databasePath,
  ApplicationDatabaseProof? databaseProof,
  ProfileDatabaseLease? databaseLease,
});

typedef ProfileDatabaseLease = ({String path, Future<void> Function() close});

enum ApplicationUpdateCheckpoint {
  intentRegistered,
  packageValidated,
  previousVersionPreserved,
  preliminaryHealthStarted,
  provisionalSelection,
  awaitingOperationalProof,
  operationalProofReceived,
  rollbackProvisional,
  confirmedBeforeCleanup,
  migrationStarted,
}

final class ApplicationUpdates {
  ApplicationUpdates(
    this.database,
    this.source,
    this.runner, {
    this.operationalLauncher = _launchOperational,
    this.checkpoint,
  }) : journal = ApplicationUpdateJournal(database),
       evolution = ApplicationDatabaseEvolution(database),
       versions = WindowsPath.parse(
         p.windows.join(p.windows.dirname(database), 'application-versions'),
         localOnly: true,
       );
  final String database;
  final ReleaseSource source;
  final ProcessRunner runner;
  final OperationalLauncher operationalLauncher;
  final Future<void> Function(ApplicationUpdateCheckpoint)? checkpoint;
  final ApplicationUpdateJournal journal;
  final ApplicationDatabaseEvolution evolution;
  final WindowsPath versions;

  String get lockPath =>
      p.windows.join(p.windows.dirname(database), 'execution.lock');

  Future<({String path, int schema, ApplicationDatabaseProof? proof})>
  _activeDatabase() async {
    final proof = await journal.activeDatabase();
    if (proof != null) {
      return (
        path: await evolution.openSelected(proof),
        schema: proof.schema,
        proof: proof,
      );
    }
    return (
      path: database,
      schema: await applicationDatabaseSchema(database),
      proof: null,
    );
  }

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
    final schema = (await _activeDatabase()).schema;
    await journal.change(
      current.phase,
      _withPhase(current, ApplicationUpdatePhase.preparing),
      clearDatabaseCandidate: true,
    );
    try {
      await checkpoint?.call(ApplicationUpdateCheckpoint.intentRegistered);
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
          final record = _applicationArchiveRegistration(registry, stageName);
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
              register: _applicationArchiveRegistration(
                registry,
                stageName,
                nameOverride: 'manifest.tmp',
              ),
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
            if (parsed.version != release.version ||
                !_acceptsSchema(parsed, schema)) {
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
            if (!_acceptsSchema(manifest, schema) ||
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
      await checkpoint?.call(ApplicationUpdateCheckpoint.packageValidated);
      await checkpoint?.call(
        ApplicationUpdateCheckpoint.previousVersionPreserved,
      );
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
        final openingFailed =
            current?.phase == ApplicationUpdatePhase.openingFailed;
        final previous = openingFailed
            ? current?.active ?? current?.previous
            : current?.previous;
        if (current == null ||
            previous == null ||
            (!openingFailed && await journal.pending())) {
          throw const UpdateFailure(UpdateProblem.unavailable);
        }
        final schema = (await _activeDatabase()).schema;
        await withApplicationBundle(versions, previous, (_, manifest) async {
          if (manifest.schema != schema) {
            throw const UpdateFailure(UpdateProblem.incompatible);
          }
          await journal.change(current.phase, (
            phase: ApplicationUpdatePhase.waiting,
            active: current.active,
            previous: current.previous,
            candidate: previous,
            rollback: true,
          ), clearDatabaseCandidate: true);
        });
      }, updating: true);

  Future<bool> _finish(RandomAccessFile lock) async {
    final current = await journal.read();
    if (current == null) return false;
    if (current.phase != ApplicationUpdatePhase.waiting) {
      if (current.phase == ApplicationUpdatePhase.health &&
          (await journal.operationalState()).databases.candidate != null) {
        await journal.abandonOperational(
          expected: ApplicationUpdatePhase.health,
        );
        return false;
      }
      if ({
        ApplicationUpdatePhase.preparing,
        ApplicationUpdatePhase.validated,
        ApplicationUpdatePhase.health,
      }.contains(current.phase)) {
        await journal.change(
          current.phase,
          _withPhase(current, ApplicationUpdatePhase.recovery),
        );
      }
      return false;
    }
    await journal.change(
      ApplicationUpdatePhase.waiting,
      _withPhase(current, ApplicationUpdatePhase.health),
    );
    try {
      await checkpoint?.call(
        ApplicationUpdateCheckpoint.preliminaryHealthStarted,
      );
      final candidate = current.candidate;
      if (candidate == null) throw const UpdateFailure(UpdateProblem.integrity);
      final selected = await _activeDatabase();
      await SqliteAuthorizedQueue.assertPublicationsSettledReadOnly(
        selected.path,
      );
      await withApplicationBundle(versions, candidate, (
        executable,
        manifest,
      ) async {
        if (!_acceptsSchema(manifest, selected.schema) ||
            (current.rollback && manifest.schema != selected.schema)) {
          throw const UpdateFailure(UpdateProblem.incompatible);
        }
        if (manifest.schema != selected.schema) {
          await _migrate(executable, manifest, selected);
        }
        final schema = manifest.schema;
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
        final openingChallenge = _challenge();
        final activation = (
          challengeHash: _challengeHash(openingChallenge),
          version: manifest.version,
          schema: schema,
        );
        await journal.beginOperational(activation);
        await checkpoint?.call(
          ApplicationUpdateCheckpoint.provisionalSelection,
        );
        if (current.rollback) {
          await checkpoint?.call(
            ApplicationUpdateCheckpoint.rollbackProvisional,
          );
        }
        // Fila e motores continuam exclusivos. Somente a candidata autorizada
        // pode avançar após obter sua própria trava compartilhada de janela.
        await lock.unlock(2, 3);
        await checkpoint?.call(
          ApplicationUpdateCheckpoint.awaitingOperationalProof,
        );
        await operationalLauncher(
          executable,
          openingChallenge,
          manifest.version,
          schema,
        );
        await checkpoint?.call(
          ApplicationUpdateCheckpoint.operationalProofReceived,
        );
        await _assertOperationalWindow(lock);
        await journal.finishOperational(activation);
      });
      return true;
    } catch (_) {
      switch ((await journal.read())?.phase) {
        case ApplicationUpdatePhase.opening:
          await journal.abandonOperational();
        case ApplicationUpdatePhase.migrating:
          await journal.abandonOperational(
            expected: ApplicationUpdatePhase.migrating,
          );
        case ApplicationUpdatePhase.health:
          if ((await journal.operationalState()).databases.candidate != null) {
            await journal.abandonOperational(
              expected: ApplicationUpdatePhase.health,
            );
          } else {
            await journal.change(
              ApplicationUpdatePhase.health,
              _withPhase(current, ApplicationUpdatePhase.recovery),
            );
          }
        default:
          break;
      }
      rethrow;
    }
  }

  static bool _acceptsSchema(ApplicationManifest manifest, int schema) =>
      manifest.schema == schema ||
      (manifest.schema > schema &&
          manifest.compatibleSourceSchemas.contains(schema));

  Future<void> _migrate(
    WindowsPath executable,
    ApplicationManifest manifest,
    ({String path, int schema, ApplicationDatabaseProof? proof}) selected,
  ) async {
    final challenge = _challenge();
    final snapshot = await evolution.stageSnapshot(
      sourcePath: selected.path,
      sourceSchema: selected.schema,
      nonce: _challenge(),
      sourceProof: selected.proof,
      registerStaging: journal.registerDatabaseStaging,
    );
    final activation = (
      challengeHash: _challengeHash(challenge),
      version: manifest.version,
      schema: manifest.schema,
    );
    await journal.beginMigration(activation, snapshot);
    await checkpoint?.call(ApplicationUpdateCheckpoint.migrationStarted);
    final report = await runner.run(
      ProcessRequest(
        executable: executable,
        workingDirectory: WindowsPath.parse(
          p.windows.dirname(executable.value),
        ),
        arguments: ['--mediaflow-update-migrate', challenge],
        timeout: const Duration(minutes: 5),
        outputLimit: 4096,
      ),
    );
    if (report.outcome != ProcessOutcome.exited ||
        report.exitCode != 0 ||
        !report.stdout
            .split(RegExp(r'[\r\n]+'))
            .contains(
              migrationProof(challenge, manifest.version, manifest.schema),
            )) {
      throw const UpdateFailure(UpdateProblem.health);
    }
    await journal.finishMigration(
      activation,
      await evolution.verifyStaged(snapshot, expectedSchema: manifest.schema),
    );
  }

  /// Entrada independente do aplicativo que migra somente a cópia autorizada.
  Future<int> migrateCandidate(String challenge, String version) async {
    if (!RegExp(r'^[a-f0-9]{48}$').hasMatch(challenge)) {
      throw const UpdateFailure(UpdateProblem.health);
    }
    final state = await journal.operationalState();
    final candidate = state.selection.candidate;
    final snapshot = state.databases.candidate;
    final activation = state.activation;
    if (state.selection.phase != ApplicationUpdatePhase.migrating ||
        candidate == null ||
        snapshot == null ||
        activation == null ||
        activation.challengeHash != _challengeHash(challenge) ||
        activation.version != version) {
      throw const UpdateFailure(UpdateProblem.health);
    }
    return withApplicationBundle(versions, candidate, (
      executable,
      manifest,
    ) async {
      final runtime = WindowsPath.parse(
        Platform.resolvedExecutable,
        localOnly: true,
      );
      if (runtime.identity != executable.identity ||
          manifest.version != version ||
          manifest.schema != activation.schema ||
          !manifest.compatibleSourceSchemas.contains(snapshot.schema)) {
        throw const UpdateFailure(UpdateProblem.incompatible);
      }
      await evolution.migrateStaged(snapshot, targetSchema: manifest.schema);
      return manifest.schema;
    });
  }

  static Future<void> _assertOperationalWindow(
    RandomAccessFile coordinator,
  ) async {
    try {
      await coordinator.lock(FileLock.exclusive, 2, 3);
    } on FileSystemException catch (error) {
      if (error.osError?.errorCode == 33) return; // ERROR_LOCK_VIOLATION
      rethrow;
    }
    await coordinator.unlock(2, 3);
    // A prova no pipe pode preceder a morte da candidata. Enquanto o lançador
    // possui os bytes 0 e 1, só o startup convidado chega ao byte de janela.
    throw const UpdateFailure(UpdateProblem.health);
  }

  /// O mesmo ponto de entrada atende à versão inicial e às versões lado a lado.
  /// Mantém o byte 2 compartilhado até o encerramento de uma janela normal.
  Future<
    ({
      RandomAccessFile? lease,
      bool delegated,
      String? databasePath,
      ProfileDatabaseLease? databaseLease,
    })
  >
  boot() async {
    await File(database).parent.create(recursive: true);
    if (await journal.pending() ||
        (await journal.read())?.phase == ApplicationUpdatePhase.recovery) {
      if (await completePending()) {
        return (
          lease: null,
          delegated: true,
          databasePath: null,
          databaseLease: null,
        );
      }
    } else if (await journal.hasStaging()) {
      try {
        await completePending();
      } on FileSystemException {
        // Uma janela em uso adia a limpeza dos temporários registrados.
      }
    }
    final lease = await File(lockPath).open(mode: FileMode.append);
    var retain = false;
    var databasePath = database;
    ProfileDatabaseLease? databaseLease;
    try {
      await lease.lock(FileLock.shared, 2, 3);
      if (await journal.pending()) {
        throw const ExecutionFailure(ExecutionIssue.busy);
      }
      final selected = (await journal.read())?.active;
      if (selected != null) {
        final profile = await _activeDatabase();
        databasePath = profile.path;
        final delegated = await withApplicationBundle(versions, selected, (
          executable,
          manifest,
        ) async {
          if (manifest.schema != profile.schema) {
            throw const UpdateFailure(UpdateProblem.incompatible);
          }
          final thisApp = WindowsPath.parse(
            Platform.resolvedExecutable,
            localOnly: true,
          );
          if (thisApp.identity == executable.identity) {
            databaseLease = await _holdProfileDatabase(profile.proof);
            databasePath = databaseLease?.path ?? profile.path;
            if (await applicationDatabaseSchema(databasePath) !=
                manifest.schema) {
              throw const UpdateFailure(UpdateProblem.incompatible);
            }
            return false;
          }
          final challenge = _challenge();
          await _launchWithProof(executable, [
            '--mediaflow-launch-ack',
            challenge,
          ], 'MEDIAFLOW_STARTED $challenge');
          return true;
        });
        if (delegated) {
          return (
            lease: null,
            delegated: true,
            databasePath: null,
            databaseLease: null,
          );
        }
      } else if (await journal.activeDatabase() != null) {
        throw const UpdateFailure(UpdateProblem.integrity);
      }
      retain = true;
      return (
        lease: lease,
        delegated: false,
        databasePath: databasePath,
        databaseLease: databaseLease,
      );
    } finally {
      if (!retain) {
        await databaseLease?.close();
        await lease.close();
      }
    }
  }

  /// O processo indicado precisa comprovar a própria identidade e obter a
  /// trava de janela enquanto o lançador mantém fila e motores exclusivos.
  Future<OperationalStartup> beginOperationalStartup(String challenge) async {
    if (!RegExp(r'^[a-f0-9]{48}$').hasMatch(challenge)) {
      throw const UpdateFailure(UpdateProblem.health);
    }
    final lease = await File(lockPath).open(mode: FileMode.append);
    var retain = false;
    ProfileDatabaseLease? databaseLease;
    try {
      await lease.lock(FileLock.shared, 2, 3);
      final state = await journal.operationalState();
      final activation = state.activation;
      final candidate = state.selection.candidate;
      final databaseProof = state.databases.candidate ?? state.databases.active;
      if (state.selection.phase != ApplicationUpdatePhase.opening ||
          activation == null ||
          candidate == null ||
          activation.challengeHash != _challengeHash(challenge)) {
        throw const UpdateFailure(UpdateProblem.health);
      }
      if (state.databases.candidate case final staged?) {
        await evolution.verifyStaged(staged, expectedSchema: activation.schema);
      }
      databaseLease = await _holdProfileDatabase(databaseProof);
      final databasePath = databaseLease?.path ?? database;
      await withApplicationBundle(versions, candidate, (
        executable,
        manifest,
      ) async {
        final runtime = WindowsPath.parse(
          Platform.resolvedExecutable,
          localOnly: true,
        );
        if (runtime.identity != executable.identity ||
            manifest.version != activation.version ||
            manifest.schema != activation.schema ||
            await applicationDatabaseSchema(databasePath, operational: true) !=
                activation.schema) {
          throw const UpdateFailure(UpdateProblem.incompatible);
        }
      });
      retain = true;
      return (
        lease: lease,
        activation: activation,
        candidate: candidate,
        databasePath: databasePath,
        databaseProof: databaseProof,
        databaseLease: databaseLease,
      );
    } finally {
      if (!retain) {
        await databaseLease?.close();
        await lease.close();
      }
    }
  }

  /// Mantém a identidade da geração selecionada até o encerramento da janela.
  Future<ProfileDatabaseLease?> _holdProfileDatabase(
    ApplicationDatabaseProof? proof,
  ) async {
    if (proof == null) return null;
    final resolved = Completer<String>();
    final release = Completer<void>();
    final pinned = evolution.withSelected(proof, (path) async {
      resolved.complete(path);
      await release.future;
    });
    unawaited(
      pinned.then<void>(
        (_) {},
        onError: (Object error, StackTrace trace) {
          if (!resolved.isCompleted) resolved.completeError(error, trace);
        },
      ),
    );
    return (
      path: await resolved.future,
      close: () async {
        if (!release.isCompleted) release.complete();
        await pinned;
      },
    );
  }

  Future<void> waitForOperationalCommit(OperationalStartup startup) async {
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 35)) {
      final state = await journal.operationalState();
      final phase = state.selection.phase;
      if (state.activation != startup.activation) break;
      if (phase == ApplicationUpdatePhase.confirmed ||
          phase == ApplicationUpdatePhase.rolledBack) {
        if (state.selection.active != startup.candidate ||
            state.databases.active != startup.databaseProof) {
          break;
        }
        // Evita iniciar a recuperação da fila antes de o lançador devolver a trava.
        try {
          await startup.lease.lock(FileLock.shared, 0, 1);
          await startup.lease.unlock(0, 1);
          return;
        } on FileSystemException {
          // A janela ainda aguarda o encerramento da transição.
        }
      } else if (phase != ApplicationUpdatePhase.opening) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    throw const UpdateFailure(UpdateProblem.health);
  }

  Future<bool> completePending() async {
    final lock = await File(lockPath).open(mode: FileMode.append);
    try {
      // A seleção só muda depois que fila, motores e janelas liberam o perfil.
      await lock.lock(FileLock.exclusive, 0, 2);
      final phase = (await journal.read())?.phase;
      if (phase == ApplicationUpdatePhase.opening ||
          phase == ApplicationUpdatePhase.migrating) {
        // Sem o coordenador, a candidata pode estar aguardando o diário com o
        // byte 2 compartilhado. Sinalize a falha antes de exigir esse byte.
        await journal.abandonOperational(expected: phase!);
        return false;
      }
      if (phase == ApplicationUpdatePhase.openingFailed) return false;
      await lock.lock(FileLock.exclusive, 2, 3);
      var delegated = false;
      try {
        delegated = await _finish(lock);
      } on UpdateFailure {
        // A seleção anterior é conferida novamente no ponto de entrada.
      } on ExecutionFailure catch (error) {
        if (error.issue != ExecutionIssue.uncertain) rethrow;
      }
      if (delegated) {
        await checkpoint?.call(
          ApplicationUpdateCheckpoint.confirmedBeforeCleanup,
        );
      }
      try {
        await _recoverStaging(recoverDatabase: true);
      } catch (_) {
        if (!delegated) rethrow;
        // Uma limpeza adiada não revoga a confirmação durável já gravada.
      }
      return delegated;
    } finally {
      await lock.close();
    }
  }

  Future<void> _recoverStaging({bool recoverDatabase = false}) async {
    final observed = await journal.read();
    if (observed == null || await journal.pending()) return;
    if (recoverDatabase) await _recoverUnmigratedDatabases();
    if (!await Directory(versions.value).exists()) return;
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

  Future<void> _recoverUnmigratedDatabases() async {
    final pending = await journal.unfinishedDatabaseStaging();
    if (pending.isEmpty) return;
    final selection = (await journal.operationalState()).databases;
    final protected = {selection.active?.name, selection.candidate?.name};
    final parent = WindowsPath.parse(
      p.windows.dirname(database),
      localOnly: true,
    );
    await withPinnedUpdateDirectory(parent, (directory) async {
      for (final snapshot in pending) {
        if (protected.contains(snapshot.name) ||
            directory.physicalKey != snapshot.directoryIdentity ||
            !RegExp(
              r'^application-db-[a-f0-9]{48}\.sqlite$',
            ).hasMatch(snapshot.name)) {
          continue;
        }
        final path = directory.file(snapshot.name);
        if (['-wal', '-shm', '-journal'].any(
          (suffix) =>
              FileSystemEntity.typeSync(
                '${path.value}$suffix',
                followLinks: false,
              ) !=
              FileSystemEntityType.notFound,
        )) {
          continue;
        }
        if (removeRegisteredLocalFile(path, snapshot.fileIdentity)) {
          await journal.forgetUnmigratedDatabase(snapshot.name);
        }
      }
    });
  }

  Future<void> restoreFromRecovery() async {
    final lock = await File(lockPath).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive, 0, 1);
      await SqliteAuthorizedQueue.assertPublicationsSettledReadOnly(
        (await _activeDatabase()).path,
      );
      await requestRollbackWhileHeld();
    } finally {
      await lock.close();
    }
  }

  static String _challengeHash(String challenge) =>
      sha256.convert(utf8.encode(challenge)).toString();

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

String migrationProof(String challenge, String version, int schema) =>
    'MEDIAFLOW_MIGRATED $challenge $version $schema';

Future<void> _launchOperational(
  WindowsPath executable,
  String challenge,
  String version,
  int schema,
) => _launchWithProof(executable, [
  '--mediaflow-update-start',
  challenge,
], operationalProof(challenge, version, schema));

String operationalProof(String challenge, String version, int schema) =>
    'MEDIAFLOW_OPERATIONAL $challenge $version $schema';

Future<void> _launchWithProof(
  WindowsPath executable,
  List<String> arguments,
  String proof,
) async {
  Process? process;
  try {
    process = await Process.start(
      executable.value,
      arguments,
      workingDirectory: p.windows.dirname(executable.value),
      mode: ProcessStartMode.detachedWithStdio,
      runInShell: false,
    );
    await process.stdin.close();
    final errors = process.stderr.listen((_) {});
    try {
      var bytes = 0;
      await process.stdout
          .takeWhile((chunk) => (bytes += chunk.length) <= 4096)
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .firstWhere((line) => line == proof)
          .timeout(const Duration(seconds: 30));
    } finally {
      await errors.cancel();
    }
  } catch (_) {
    process?.kill();
    throw const UpdateFailure(UpdateProblem.health);
  }
}

// A extração acontece em um isolate. O registrador transporta apenas o
// caminho do diário e os nomes registrados, sem callbacks da interface.
Future<void> Function(String, String) _applicationArchiveRegistration(
  ApplicationUpdateJournal journal,
  String stage, {
  String? nameOverride,
}) =>
    (name, identity) =>
        journal.registerEntry(stage, nameOverride ?? name, identity);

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

Future<int> applicationDatabaseSchema(
  String database, {
  bool operational = false,
}) => Isolate.run(() {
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
    if (operational) {
      db.select('SELECT key, value FROM settings');
      db.select('SELECT download_limit, processing_limit FROM queue_settings');
      db.select('SELECT id, state FROM authorized_batches LIMIT 1');
      db.select('SELECT id, status FROM jobs LIMIT 1');
    }
    return schema;
  } finally {
    db.close();
  }
});
