import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../data/sqlite/sqlite_infrastructure_settings.dart';
import '../../data/sqlite/sqlite_managed_updates.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../engines/engine_manager.dart';
import '../engines/windows_engine_files.dart';
import '../execution/encoder_diagnostics.dart';
import '../execution/external_media.dart';
import '../execution/windows_publication.dart';
import '../process/process_runner.dart';
import 'managed_bundle.dart';
import 'official_releases.dart';
import 'original_engine_configuration.dart';
import 'update_zip.dart';
import 'windows_storage_probe.dart';
import 'yt_dlp_signature.dart';

final class ManagedEngineUpdates {
  const ManagedEngineUpdates(
    this.settings,
    this.store,
    this.source,
    this.runner,
    this.engines,
  );

  final SqliteInfrastructureSettings settings;
  final SqliteManagedUpdates store;
  final ReleaseSource source;
  final ProcessRunner runner;
  final EngineManager engines;

  Future<List<EngineStatus>> inspect(
    UpdateComponent component,
    ProcessCancellation signal,
  ) async {
    final active = await settings.load();
    return Future.wait(
      component.engines.map(
        (kind) => engines.inspectEngine(kind, active, cancellation: signal),
      ),
    );
  }

  Future<void> installWhileHeld(
    OfficialRelease release,
    ProcessCancellation signal,
    void Function(int, int) progress,
  ) async {
    final component = release.component;
    final digest = release.sha256;
    final size = release.size;
    if (component.engines.isEmpty || digest == null || size == null) {
      throw const UpdateFailure(UpdateProblem.unavailable);
    }
    final active = await store.selection(component);
    final versions = await inspect(component, signal);
    for (final engine in versions) {
      final version = engine.version;
      if (version != null &&
          (compareStableVersions(release.version, version) ?? 0) <= 0) {
        throw const UpdateFailure(UpdateProblem.downgrade);
      }
    }
    final root = managedRoot(settings.location);
    return withEngineActivity(
      settings.location,
      () => withPinnedUpdateDirectory(root, (base) async {
        final original = active.active == null
            ? await captureOriginalEngines(
                component,
                await settings.loadManual(),
                EngineManager(runner, const WindowsEngineFiles()),
                signal,
              )
            : null;
        final disk = await const WindowsStorageProbe().inspect(base.path);
        if (disk.state != StorageState.writable ||
            (disk.availableBytes ?? 0) < size + 600 * 1024 * 1024) {
          throw const UpdateFailure(UpdateProblem.space);
        }
        _cancelled(signal);
        final folder = await Directory(base.path.value).createTemp('bundle-');
        final stage = WindowsPath.parse(folder.path, localOnly: true);
        return withPinnedUpdateDirectory(stage, (candidate) async {
          final name = p.windows.basename(candidate.path.value);
          final intent = await store.stage(
            release,
            jsonEncode({
              'directory': name,
              'identity': candidate.physicalKey,
              'releaseDigest': digest,
            }),
          );
          final record = _managedArchiveRegistration(store, intent);
          try {
            final package = candidate.file('package.bin');
            final origin = source;
            if (origin is OfficialReleases) {
              await origin.downloadRegistered(
                release,
                File(package.value),
                signal,
                progress,
                register: (identity) => record('package.bin', identity),
              );
            } else {
              await origin.download(
                release,
                File(package.value),
                signal,
                progress,
              );
              await candidate.withFile(
                'package.bin',
                (stamp) => record('package.bin', stamp.physicalKey),
              );
            }
            final extracted = await candidate.withFile('package.bin', (
              observed,
            ) async {
              if (observed.sha256 != digest || observed.bytes != size) {
                throw const UpdateFailure(UpdateProblem.integrity);
              }
              _cancelled(signal);
              switch (component) {
                case UpdateComponent.ytDlp:
                  await verifyYtDlpSignature(
                    source,
                    release,
                    candidate,
                    runner,
                    signal,
                    register: record,
                  );
                  final target = candidate.file(EngineKind.ytDlp.executable);
                  final identity = await writeNewLocalFile(
                    target,
                    File(package.value).openRead(),
                    register: (identity) =>
                        record(EngineKind.ytDlp.executable, identity),
                  );
                  return (
                    package: observed,
                    members: {
                      EngineKind.ytDlp.executable: (
                        identity: identity,
                        sha256: digest,
                      ),
                    },
                  );
                case UpdateComponent.ffmpeg:
                  final prefix = 'ffmpeg-${release.version}-essentials_build';
                  final members = await extractUpdateZip(
                    package.value,
                    {
                      for (final kind in component.engines)
                        '$prefix/bin/${kind.executable}': candidate
                            .file(kind.executable)
                            .value,
                      '$prefix/LICENSE': candidate.file('LICENSE').value,
                    },
                    {'$prefix/bin/ffplay.exe'},
                    register: record,
                  );
                  return (
                    package: observed,
                    members: {
                      for (final entry in members.entries)
                        p.url.basename(entry.key): entry.value,
                    },
                  );
                case UpdateComponent.deno:
                  final members = await extractUpdateZip(
                    package.value,
                    {'deno.exe': candidate.file('deno.exe').value},
                    const {},
                    register: record,
                  );
                  return (package: observed, members: members);
                case UpdateComponent.mediaFlow:
                  throw const UpdateFailure(UpdateProblem.unavailable);
              }
            });
            final proof = ManagedBundle(
              release.version,
              name,
              candidate.physicalKey,
              digest,
              {
                for (final kind in component.engines)
                  kind: await candidate.withFile(
                    kind.executable,
                    (stamp) async => stamp,
                  ),
              },
            );
            for (final entry in proof.files.entries) {
              final authored = extracted.members[entry.key.executable];
              if (authored == null ||
                  authored.sha256 != entry.value.sha256 ||
                  authored.identity != entry.value.physicalKey) {
                throw const UpdateFailure(UpdateProblem.integrity);
              }
            }
            await proof.withVerified(root, (verified) async {
              await _health(component, release.version, verified, signal);
              _cancelled(signal);
              await store.activate(
                component,
                intent,
                proof.encode(),
                active,
                original: original,
              );
            });
            try {
              removeRegisteredLocalFile(package, extracted.package.physicalKey);
            } catch (_) {
              // A ativação confirmada preserva um temporário de identidade inconclusiva.
            }
          } catch (_) {
            await store.finishInterrupted(intent: intent);
            rethrow;
          }
        });
      }, create: true),
      updating: true,
    );
  }

  Future<void> rollbackWhileHeld(
    UpdateComponent component,
    ProcessCancellation signal,
  ) async {
    final selection = await store.selection(component);
    final rollback = selection.previous;
    if (rollback == null) throw const UpdateFailure(UpdateProblem.unavailable);
    final proof = ManagedBundle.decode(component, rollback);
    await withEngineActivity(
      settings.location,
      () =>
          proof.withVerified(managedRoot(settings.location), (directory) async {
            await _health(component, proof.version, directory, signal);
            _cancelled(signal);
            await store.rollback(component, proof.version, selection);
          }),
      updating: true,
    );
  }

  Future<void> restoreOriginalWhileHeld(
    UpdateComponent component,
    ProcessCancellation signal,
  ) => withEngineActivity(settings.location, () async {
    final active = (await store.selection(component)).active;
    final original = await store.original(component);
    if (active == null || original == null) {
      throw const UpdateFailure(UpdateProblem.unavailable);
    }
    await withOriginalEngines(
      component,
      original,
      EngineManager(runner, const WindowsEngineFiles()),
      signal,
      () => store.restoreOriginal(component, active, original),
    );
  }, updating: true);

  Future<void> _health(
    UpdateComponent component,
    String version,
    UpdateDirectory directory,
    ProcessCancellation signal,
  ) async {
    final candidate = InfrastructureSettings({
      for (final kind in component.engines)
        InfrastructurePath.values.byName(kind.name): directory.file(
          kind.executable,
        ),
    });
    final inspection = EngineManager(runner, const WindowsEngineFiles());
    for (final kind in component.engines) {
      _cancelled(signal);
      final status = await inspection.inspectEngine(
        kind,
        candidate,
        cancellation: signal,
      );
      if (status.state != EngineState.available ||
          compareStableVersions(version, status.version ?? '') != 0) {
        throw const UpdateFailure(UpdateProblem.health);
      }
    }
    if (component == UpdateComponent.ytDlp) {
      final result = await runner.run(
        ProcessRequest(
          executable: directory.file('yt-dlp.exe'),
          workingDirectory: directory.path,
          arguments: const [
            '--ignore-config',
            '--no-plugin-dirs',
            '--list-extractors',
          ],
          timeout: const Duration(seconds: 20),
          outputLimit: 128 * 1024,
        ),
        cancellation: signal,
      );
      _cancelled(signal);
      if (result.exitCode != 0 ||
          !result.stdout.split(RegExp(r'[\r\n]+')).contains('youtube')) {
        throw const UpdateFailure(UpdateProblem.health);
      }
      return;
    }
    final root = managedRoot(settings.location);
    await withPinnedUpdateDirectory(root, (base) async {
      final temp = await Directory(base.path.value).createTemp('check-');
      final scratch = WindowsPath.parse(temp.path, localOnly: true);
      await withPinnedUpdateDirectory(scratch, (tests) async {
        final intent = await store.stage(
          (
            component: component,
            version: version,
            tag: version,
            publishedAt: DateTime.now(),
            asset: null,
            sha256: null,
            size: null,
          ),
          jsonEncode({
            'directory': p.windows.basename(scratch.value),
            'identity': tests.physicalKey,
          }),
        );
        Future<void> record(String name, String identity) =>
            store.recordStagingFile(intent, name, identity);
        try {
          switch (component) {
            case UpdateComponent.ffmpeg:
              await _testFfmpeg(candidate, tests, signal, record);
            case UpdateComponent.deno:
              const name = 'health.js';
              final script = tests.file(name);
              await writeNewLocalFile(
                script,
                Stream.value(utf8.encode('console.log(11 * 13);\n')),
                register: (identity) => record(name, identity),
              );
              final result = await runner.run(
                ProcessRequest(
                  executable: directory.file('deno.exe'),
                  workingDirectory: tests.path,
                  arguments: [
                    'run',
                    '--no-config',
                    '--cached-only',
                    '--no-prompt',
                    script.value,
                  ],
                ),
                cancellation: signal,
              );
              _cancelled(signal);
              if (result.exitCode != 0 || result.stdout.trim() != '143') {
                throw const UpdateFailure(UpdateProblem.health);
              }
            default:
              throw const UpdateFailure(UpdateProblem.unavailable);
          }
        } finally {
          await store.finishInterrupted(intent: intent);
        }
      });
    });
  }

  Future<void> _testFfmpeg(
    InfrastructureSettings candidate,
    UpdateDirectory tests,
    ProcessCancellation signal,
    Future<void> Function(String, String) record,
  ) async {
    final ffmpeg = candidate.executable(EngineKind.ffmpeg)!;
    final ffprobe = candidate.executable(EngineKind.ffprobe)!;
    final mp4 = tests.file('validation.mp4');
    final mp3 = tests.file('validation.mp3');
    final remux = tests.file('remux.mkv');
    final caption = tests.file('validation.vtt');
    final finalMp4 = tests.file('captioned.mp4');
    Future<void> convert(List<String> arguments) async {
      _cancelled(signal);
      final result = await runner.run(
        ProcessRequest(
          executable: ffmpeg,
          workingDirectory: tests.path,
          arguments: [
            '-nostdin',
            '-hide_banner',
            '-loglevel',
            'error',
            '-n',
            ...arguments,
          ],
          timeout: const Duration(seconds: 30),
          outputLimit: 4096,
        ),
        cancellation: signal,
      );
      _cancelled(signal);
      if (result.outcome != ProcessOutcome.exited || result.exitCode != 0) {
        throw const UpdateFailure(UpdateProblem.health);
      }
      final output = p.windows.basename(arguments.last);
      await tests.withFile(
        output,
        (stamp) => record(output, stamp.physicalKey),
      );
    }

    final ff = FfMedia(runner);
    Future<ProbedMedia> probe(WindowsPath path) =>
        ff.inspect(ffprobe, path, signal);
    await convert([
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=128x72:r=24',
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440',
      '-t',
      '1',
      '-c:v',
      'libx264',
      '-pix_fmt',
      'yuv420p',
      '-c:a',
      'aac',
      mp4.value,
    ]);
    final base = await probe(mp4);
    if (base.video?.codec != 'h264' || base.audio?.codec != 'aac') {
      throw const UpdateFailure(UpdateProblem.health);
    }
    await convert([
      '-i',
      mp4.value,
      '-vn',
      '-c:a',
      'libmp3lame',
      '-b:a',
      '128k',
      mp3.value,
    ]);
    if ((await probe(mp3)).audio?.codec != 'mp3') {
      throw const UpdateFailure(UpdateProblem.health);
    }
    await convert(['-i', mp4.value, '-c', 'copy', remux.value]);
    final copy = await probe(remux);
    if (copy.video?.codec != 'h264' || copy.audio?.codec != 'aac') {
      throw const UpdateFailure(UpdateProblem.health);
    }
    await writeNewLocalFile(
      caption,
      Stream.value(
        utf8.encode('WEBVTT\n\n00:00:00.000 --> 00:00:00.800\nValidação\n'),
      ),
      register: (identity) => record('validation.vtt', identity),
    );
    await convert([
      '-i',
      mp4.value,
      '-i',
      caption.value,
      '-map',
      '0:v:0',
      '-map',
      '0:a:0',
      '-map',
      '1:s:0',
      '-c:v',
      'copy',
      '-c:a',
      'copy',
      '-c:s',
      'mov_text',
      finalMp4.value,
    ]);
    final embedded = await probe(finalMp4);
    final streams =
        (jsonDecode(embedded.json) as Map<String, dynamic>)['streams'] as List;
    if (embedded.video?.codec != 'h264' ||
        embedded.audio?.codec != 'aac' ||
        !streams.whereType<Map>().any(
          (stream) => stream['codec_name'] == 'mov_text',
        )) {
      throw const UpdateFailure(UpdateProblem.health);
    }
    await EncoderDiagnostics(runner).inspect(ffmpeg, ffprobe, signal);
  }

  static void _cancelled(ProcessCancellation signal) {
    if (signal.isCancelled) throw const UpdateFailure(UpdateProblem.cancelled);
  }
}

// A extração recebe somente a referência SQLite e o ID da intenção no isolate.
Future<void> Function(String, String) _managedArchiveRegistration(
  SqliteManagedUpdates store,
  int intent,
) =>
    (name, identity) =>
        store.recordStagingFile(intent, p.url.basename(name), identity);
