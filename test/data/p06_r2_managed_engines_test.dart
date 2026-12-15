import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/data/sqlite/sqlite_technical_log.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/audited_process_runner.dart';
import 'package:mediaflow/services/infrastructure/managed_bundle.dart';
import 'package:mediaflow/services/infrastructure/managed_engine_updates.dart';
import 'package:mediaflow/services/infrastructure/managed_update_recovery.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/infrastructure/original_engine_configuration.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

import '../fixtures/update_fixture_zip.dart';

const _version = '2026.12.9';
const _nextVersion = '2026.12.10';
const _components = [
  UpdateComponent.ytDlp,
  UpdateComponent.ffmpeg,
  UpdateComponent.deno,
];

void main() {
  late Directory root;
  late SqliteInfrastructureSettings settings;
  late SqliteManagedUpdates store;
  late _EngineRunner runner;
  late EngineManager engines;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mf-r2-engines-');
    addTearDown(() => root.delete(recursive: true));
    final file = File(p.join(root.path, 'test.db'));
    MediaDatabase.open(file).close();
    settings = SqliteInfrastructureSettings(file.path);
    store = SqliteManagedUpdates(file.path);
    runner = _EngineRunner();
    engines = EngineManager(runner, const WindowsEngineFiles());
  });

  ManagedEngineUpdates service(_Package package) =>
      ManagedEngineUpdates(settings, store, package, runner, engines);

  Future<T> exclusive<T>(Future<T> Function() action) async {
    final lock = await File(
      p.join(root.path, 'execution.lock'),
    ).open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive, 0, 1);
      return await action();
    } finally {
      await lock.close();
    }
  }

  Future<ManagedBundle> stageActive(
    UpdateComponent component,
    String name, {
    String? original,
    int machine = 0x8664,
    String version = _version,
  }) async {
    final directory = managedRoot(settings.location);
    final bundle = await withPinnedUpdateDirectory(directory, (base) async {
      final path = WindowsPath.parse(p.join(base.path.value, 'bundle-$name'));
      return withPinnedUpdateDirectory(path, (stage) async {
        final files = <EngineKind, ArtifactStamp>{};
        for (final kind in component.engines) {
          final target = stage.file(kind.executable);
          await writeNewLocalFile(target, Stream.value(_pe(machine: machine)));
          files[kind] = await stage.withFile(
            kind.executable,
            (stamp) async => stamp,
          );
        }
        return ManagedBundle(
          version,
          'bundle-$name',
          stage.physicalKey,
          'a' * 64,
          files,
        );
      }, create: true);
    }, create: true);
    final expected = await store.selection(component);
    final intent = await store.stage(_release(component, [1]), 'fixture');
    await store.activate(
      component,
      intent,
      bundle.encode(),
      expected,
      original: original,
    );
    return bundle;
  }

  for (final component in _components) {
    test('${component.label} exige origem e inventário oficiais', () {
      final asset = component.assetFor(_version)!;
      final data = {
        'draft': false,
        'prerelease': false,
        'tag_name': _version,
        'published_at': '2026-12-15T00:00:00Z',
        'assets': [
          {
            'name': asset,
            'state': 'uploaded',
            'size': 3,
            'digest': 'sha256:${'a' * 64}',
            'browser_download_url':
                'https://github.com/${component.repository}/releases/download/$_version/$asset',
          },
        ],
      };
      expect(parseOfficialRelease(component, data)?.asset, asset);
      final fixtureAsset =
          (data['assets']! as List<Map<String, Object>>).single;
      fixtureAsset['browser_download_url'] =
          'https://github.com/other/project/releases/download/$_version/$asset';
      expect(parseOfficialRelease(component, data), isNull);
    });

    test(
      '${component.label} preserva seleção após hash divergente e cancelamento',
      () async {
        await stageActive(component, 'active');
        final selected = await store.selection(component);
        final bytes = <int>[1, 2, 3];
        final release = _release(component, bytes, version: _nextVersion);
        final updates = service(_Package(bytes));
        await expectLater(
          exclusive(
            () => updates.installWhileHeld(
              _release(
                component,
                bytes,
                version: _nextVersion,
                digest: 'f' * 64,
              ),
              ProcessCancellation(),
              (_, _) {},
            ),
          ),
          _updateError(UpdateProblem.integrity),
        );
        final cancelled = service(_Package(bytes, cancel: true));
        await expectLater(
          exclusive(
            () => cancelled.installWhileHeld(
              release,
              ProcessCancellation(),
              (_, _) {},
            ),
          ),
          _updateError(UpdateProblem.cancelled),
        );
        expect(await store.selection(component), selected);
        expect(
          runner.requests.every(
            (request) => request.arguments.last.endsWith('version'),
          ),
          isTrue,
        );
        await exclusive(() => recoverManagedUpdateStaging(store));
        final directory = Directory(managedRoot(settings.location).value);
        expect(
          await directory.list().map((item) => p.basename(item.path)).toList(),
          ['bundle-active'],
        );
      },
      skip: !Platform.isWindows,
    );

    test(
      '${component.label} recusa rollback com conjunto anterior adulterado',
      () async {
        final previous = await stageActive(component, 'previous');
        await stageActive(component, 'active');
        final selected = await store.selection(component);
        final changed = previous.executable(
          managedRoot(settings.location),
          component.engines.last,
        );
        await File(changed.value).writeAsBytes([..._pe(), 1], flush: true);
        await expectLater(
          exclusive(
            () => service(
              _Package(const []),
            ).rollbackWhileHeld(component, ProcessCancellation()),
          ),
          _updateError(UpdateProblem.integrity),
        );
        expect(runner.requests, isEmpty);
        expect(await store.selection(component), selected);
      },
      skip: !Platform.isWindows,
    );

    test(
      '${component.label} mantém o conjunto até sondar e reverter versão anterior',
      () async {
        final previous = await stageActive(component, 'previous');
        final active = await stageActive(
          component,
          'active',
          version: _nextVersion,
        );
        final selected = await store.selection(component);
        final updates = service(_Package(const []));
        runner.functionalExitCode = 1;
        await expectLater(
          exclusive(
            () => updates.rollbackWhileHeld(component, ProcessCancellation()),
          ),
          _updateError(UpdateProblem.health),
        );
        expect(await store.selection(component), selected);
        runner.functionalExitCode = 0;
        await exclusive(
          () => updates.rollbackWhileHeld(component, ProcessCancellation()),
        );
        expect(await store.selection(component), (
          active: previous.encode(),
          previous: active.encode(),
        ));
        await previous.withVerified(
          managedRoot(settings.location),
          (_) async {},
        );
        await active.withVerified(managedRoot(settings.location), (_) async {});
        expect(previous.files.keys, unorderedEquals(component.engines));
      },
      skip: !Platform.isWindows,
    );

    test(
      '${component.label} mantém o conjunto ao perder dependência ou encontrar identidade substituída',
      () async {
        final active = await stageActive(component, 'active');
        final selected = await store.selection(component);
        final managed = managedRoot(settings.location);
        final engine = active.executable(managed, component.engines.first);
        final dependency = switch (component) {
          UpdateComponent.ytDlp => (await stageActive(
            UpdateComponent.deno,
            'runtime',
          )).executable(managed, EngineKind.deno),
          _ => active.executable(managed, component.engines.last),
        };
        final audited = AuditedProcessRunner(
          runner,
          SqliteTechnicalLog(settings.location),
          store,
        );
        Future<ProcessReport> invoke() => audited.run(
          ProcessRequest(
            executable: engine,
            dependencies: [if (component == UpdateComponent.ytDlp) dependency],
            workingDirectory: active.location(managed),
            arguments: const ['--version'],
          ),
        );
        final original = File(dependency.value);
        final saved = await original.rename('${original.path}.original');
        expect((await invoke()).outcome, ProcessOutcome.startFailed);
        await saved.copy(original.path);
        expect((await invoke()).outcome, ProcessOutcome.startFailed);
        expect(runner.requests, isEmpty);
        expect(await store.selection(component), selected);
        await original.delete();
        await saved.rename(original.path);
        expect((await invoke()).outcome, ProcessOutcome.exited);
        expect(runner.requests, hasLength(1));
      },
      skip: !Platform.isWindows,
    );

    test(
      '${component.label} recusa origem manual ausente e restaura a identidade registrada',
      () async {
        final manual = await Directory(p.join(root.path, 'manual')).create();
        for (final kind in component.engines) {
          await File(p.join(manual.path, kind.executable)).writeAsBytes(_pe());
        }
        final path = WindowsPath.parse(manual.path, localOnly: true);
        await settings.setPath(InfrastructurePath.engineDirectory, path);
        final original = await captureOriginalEngines(
          component,
          await settings.loadManual(),
          engines,
          ProcessCancellation(),
        );
        await stageActive(component, 'active', original: original);
        final selected = await store.selection(component);
        final target = p.join(manual.path, component.engines.last.executable);
        final renamed = await File(
          target,
        ).rename(p.join(manual.path, 'original.suspended'));
        final updates = service(_Package(const []));
        await expectLater(
          exclusive(
            () => updates.restoreOriginalWhileHeld(
              component,
              ProcessCancellation(),
            ),
          ),
          _updateError(UpdateProblem.originalChanged),
        );
        expect(await store.selection(component), selected);
        await File(target).writeAsBytes(_pe());
        final requestsBeforeReplacement = runner.requests.length;
        await expectLater(
          exclusive(
            () => updates.restoreOriginalWhileHeld(
              component,
              ProcessCancellation(),
            ),
          ),
          _updateError(UpdateProblem.originalChanged),
        );
        expect(runner.requests, hasLength(requestsBeforeReplacement));
        expect(await store.selection(component), selected);
        await File(target).delete();
        await renamed.rename(target);
        await exclusive(
          () => updates.restoreOriginalWhileHeld(
            component,
            ProcessCancellation(),
          ),
        );
        expect((await store.selection(component)).active, isNull);
        final restored = await settings.load();
        expect(restored.engineDirectory?.identity, path.identity);
        expect(restored.managed, isEmpty);
        expect(await store.original(component), isNull);

        final legacy = MediaDatabase.open(File(settings.location));
        try {
          legacy.connection.execute(
            'INSERT INTO original_engine_configuration VALUES (?,?)',
            [component.name, original],
          );
        } finally {
          legacy.close();
        }

        final next = await Directory(p.join(root.path, 'manual-next')).create();
        for (final kind in component.engines) {
          await File(p.join(next.path, kind.executable)).writeAsBytes(_pe());
        }
        final nextPath = WindowsPath.parse(next.path, localOnly: true);
        await settings.setPath(InfrastructurePath.engineDirectory, nextPath);
        final nextOriginal = await captureOriginalEngines(
          component,
          await settings.loadManual(),
          engines,
          ProcessCancellation(),
        );
        await stageActive(component, 'second', original: nextOriginal);
        await exclusive(
          () => updates.restoreOriginalWhileHeld(
            component,
            ProcessCancellation(),
          ),
        );
        expect(
          (await settings.load()).engineDirectory?.identity,
          nextPath.identity,
        );
        expect((await store.selection(component)).active, isNull);
      },
      skip: !Platform.isWindows,
    );
  }

  for (final component in [UpdateComponent.ffmpeg, UpdateComponent.deno]) {
    test(
      '${component.label} recusa membro ausente, PE incompatível e falha funcional',
      () async {
        Future<void> attempt(Uint8List zip, UpdateProblem problem) =>
            expectLater(
              exclusive(
                () => service(_Package(zip)).installWhileHeld(
                  _release(component, zip),
                  ProcessCancellation(),
                  (_, _) {},
                ),
              ),
              _updateError(problem),
            );

        await attempt(
          updateFixtureZip({
            'unrelated.txt': [1],
          }),
          UpdateProblem.integrity,
        );
        await attempt(
          _engineZip(component, _pe(machine: 0x14c)),
          UpdateProblem.health,
        );
        expect(runner.requests, isEmpty);

        runner.functionalExitCode = 1;
        await attempt(_engineZip(component, _pe()), UpdateProblem.health);
        expect(runner.requests.length, component.engines.length + 1);
        expect(
          runner.requests.last.arguments,
          contains(
            component == UpdateComponent.ffmpeg ? 'lavfi' : '--cached-only',
          ),
        );
        expect((await store.selection(component)).active, isNull);
      },
      skip: !Platform.isWindows,
    );
  }

  test(
    'yt-dlp recusa a prova de assinatura inválida antes de executar a candidata',
    () async {
      const component = UpdateComponent.ytDlp;
      final bytes = _pe();
      final source = _Package(bytes);
      await expectLater(
        exclusive(
          () => service(source).installWhileHeld(
            _release(component, bytes),
            ProcessCancellation(),
            (_, _) {},
          ),
        ),
        _updateError(UpdateProblem.signature),
      );
      final system = Platform.environment['ProgramFiles'];
      if (system != null) {
        final directory = WindowsPath.parse(
          p.join(system, 'Git', 'usr', 'bin'),
        );
        final gpg = await const WindowsEngineFiles().inspect(
          WindowsPath.parse(p.join(directory.value, 'gpgv.exe')),
          trustedDirectory: directory,
        );
        if (gpg.state == EngineState.available) {
          expect(source.signatureInputs, ['public.key']);
        }
      }
      expect(runner.requests, isEmpty);
      expect((await store.selection(component)).active, isNull);
    },
    skip: !Platform.isWindows,
  );

  test(
    'yt-dlp recusa PE incompatível no rollback de executável avulso',
    () async {
      const component = UpdateComponent.ytDlp;
      await stageActive(component, 'previous', machine: 0x14c);
      await stageActive(component, 'active', version: _nextVersion);
      final selected = await store.selection(component);
      await expectLater(
        exclusive(
          () => service(
            _Package(const []),
          ).rollbackWhileHeld(component, ProcessCancellation()),
        ),
        _updateError(UpdateProblem.health),
      );
      expect(runner.requests, isEmpty);
      expect(await store.selection(component), selected);
    },
    skip: !Platform.isWindows,
  );

  test(
    'Deno seleciona pacote íntegro com sondagem local simulada e reverte pacote atestado',
    () async {
      const component = UpdateComponent.deno;
      final previous = await stageActive(component, 'previous');
      final zip = _engineZip(component, _pe());
      runner.candidateVersion = _nextVersion;
      final updates = service(_Package(zip));
      await exclusive(
        () => updates.installWhileHeld(
          _release(component, zip, version: _nextVersion),
          ProcessCancellation(),
          (_, _) {},
        ),
      );
      final installed = await store.selection(component);
      expect(
        ManagedBundle.decode(component, installed.active!).version,
        _nextVersion,
      );
      expect(installed.previous, previous.encode());
      expect(runner.requests.last.arguments, contains('--cached-only'));

      await exclusive(
        () => updates.rollbackWhileHeld(component, ProcessCancellation()),
      );
      expect(await store.selection(component), (
        active: installed.previous,
        previous: installed.active,
      ));
    },
    skip: !Platform.isWindows,
  );

  for (final component in _components) {
    test(
      '${component.label} respeita a trava de atividade dos motores',
      () async {
        final payload = component == UpdateComponent.ytDlp
            ? _pe()
            : _engineZip(component, _pe());
        final source = _Package(payload);
        await withEngineActivity(settings.location, () async {
          await expectLater(
            exclusive(
              () => service(source).installWhileHeld(
                _release(component, payload),
                ProcessCancellation(),
                (_, _) {},
              ),
            ),
            throwsA(
              isA<ExecutionFailure>().having(
                (error) => error.issue,
                'issue',
                ExecutionIssue.busy,
              ),
            ),
          );
        });
        expect(source.downloads, 0);
        expect((await store.selection(component)).active, isNull);
      },
      skip: !Platform.isWindows,
    );
  }
}

Matcher _updateError(UpdateProblem problem) => throwsA(
  isA<UpdateFailure>().having((error) => error.problem, 'problem', problem),
);

OfficialRelease _release(
  UpdateComponent component,
  List<int> bytes, {
  String version = _version,
  String? digest,
}) => (
  component: component,
  version: version,
  tag: version,
  publishedAt: DateTime.utc(2026, 12, 15),
  asset: component.assetFor(version),
  sha256: digest ?? sha256.convert(bytes).toString(),
  size: bytes.length,
);

final class _Package implements ReleaseSource {
  _Package(this.bytes, {this.cancel = false});

  final List<int> bytes;
  final bool cancel;
  final signatureInputs = <String>[];
  int downloads = 0;

  @override
  Future<OfficialRelease?> latest(
    UpdateComponent component,
    ProcessCancellation signal,
  ) async => null;

  @override
  Future<void> download(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress,
  ) async {
    downloads++;
    await output.writeAsBytes(bytes, flush: true);
    if (cancel) signal.cancel();
  }

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) async {
    signatureInputs.add(name);
    return utf8.encode('prova de assinatura sintética inválida');
  }
}

final class _EngineRunner implements ProcessRunner {
  final requests = <ProcessRequest>[];
  int functionalExitCode = 0;
  String candidateVersion = _version;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    requests.add(request);
    final executable = p.basenameWithoutExtension(request.executable.value);
    final previous =
        p.basename(p.dirname(request.executable.value)) == 'bundle-previous';
    final version = previous ? _version : candidateVersion;
    if (request.arguments.last.endsWith('version')) {
      return ProcessReport(
        ProcessOutcome.exited,
        exitCode: 0,
        stdout: switch (executable) {
          'yt-dlp' => version,
          'deno' => 'deno $version',
          _ => '$executable version $version',
        },
      );
    }
    if (functionalExitCode == 0 &&
        executable == 'ffmpeg' &&
        request.arguments.contains('-n')) {
      await File(request.arguments.last).writeAsBytes([1, 2, 3]);
    }
    final output = request.arguments.last;
    if (functionalExitCode == 0 &&
        executable == 'ffprobe' &&
        request.arguments.contains('-show_entries')) {
      return ProcessReport(
        ProcessOutcome.exited,
        exitCode: 0,
        stdout: jsonEncode({
          'format': {'duration': '1'},
          'streams': [
            if (!output.endsWith('.mp3'))
              {
                'index': 0,
                'codec_type': 'video',
                'codec_name': 'h264',
                'disposition': {'attached_pic': 0},
              },
            {
              'index': 1,
              'codec_type': 'audio',
              'codec_name': output.endsWith('.mp3') ? 'mp3' : 'aac',
            },
            if (output.endsWith('captioned.mp4'))
              {'index': 2, 'codec_type': 'subtitle', 'codec_name': 'mov_text'},
          ],
        }),
      );
    }
    return ProcessReport(
      ProcessOutcome.exited,
      exitCode: functionalExitCode,
      stdout: request.arguments.contains('--list-extractors')
          ? 'youtube\n'
          : '143',
    );
  }
}

// PE suficiente para verificar cabeçalho, usado apenas com ProcessRunner simulado.
Uint8List _pe({int machine = 0x8664}) {
  final image = ByteData(96)
    ..setUint16(0, 0x5a4d, Endian.little)
    ..setUint32(60, 64, Endian.little)
    ..setUint32(64, 0x4550, Endian.little)
    ..setUint16(68, machine, Endian.little)
    ..setUint16(86, 2, Endian.little)
    ..setUint16(88, 0x20b, Endian.little);
  return image.buffer.asUint8List();
}

Uint8List _engineZip(UpdateComponent component, Uint8List pe) {
  if (component == UpdateComponent.deno) {
    return updateFixtureZip({'deno.exe': pe});
  }
  const prefix = 'ffmpeg-$_version-essentials_build';
  return updateFixtureZip({
    for (final kind in component.engines) '$prefix/bin/${kind.executable}': pe,
    '$prefix/LICENSE': ascii.encode('fixture'),
  });
}
