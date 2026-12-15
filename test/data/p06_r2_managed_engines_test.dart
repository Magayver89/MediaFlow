import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/infrastructure/managed_bundle.dart';
import 'package:mediaflow/services/infrastructure/managed_engine_updates.dart';
import 'package:mediaflow/services/infrastructure/managed_update_recovery.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/infrastructure/original_engine_configuration.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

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
  }) async {
    final directory = managedRoot(settings.location);
    final bundle = await withPinnedUpdateDirectory(directory, (base) async {
      final path = WindowsPath.parse(p.join(base.path.value, 'bundle-$name'));
      return withPinnedUpdateDirectory(path, (stage) async {
        final files = <EngineKind, ArtifactStamp>{};
        for (final kind in component.engines) {
          final target = stage.file(kind.executable);
          await writeNewLocalFile(target, Stream.value(_pe()));
          files[kind] = await stage.withFile(
            kind.executable,
            (stamp) async => stamp,
          );
        }
        return ManagedBundle(
          _version,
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
          _zip({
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

  test(
    'a trava de atividade de motores impede outra atualização',
    () async {
      const component = UpdateComponent.deno;
      final zip = _engineZip(component, _pe());
      final source = _Package(zip);
      await withEngineActivity(settings.location, () async {
        await expectLater(
          exclusive(
            () => service(source).installWhileHeld(
              _release(component, zip),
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
    return ProcessReport(
      ProcessOutcome.exited,
      exitCode: functionalExitCode,
      stdout: '143',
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
  if (component == UpdateComponent.deno) return _zip({'deno.exe': pe});
  const prefix = 'ffmpeg-$_version-essentials_build';
  return _zip({
    for (final kind in component.engines) '$prefix/bin/${kind.executable}': pe,
    '$prefix/LICENSE': ascii.encode('fixture'),
  });
}

Uint8List _zip(Map<String, List<int>> entries) {
  final files = BytesBuilder();
  final directory = BytesBuilder();
  for (final MapEntry(key: name, value: data) in entries.entries) {
    final encodedName = ascii.encode(name);
    final compressed = ZLibEncoder(raw: true).convert(data);
    final gzipData = Uint8List.fromList(gzip.encode(data));
    final crc = ByteData.sublistView(
      gzipData,
    ).getUint32(gzipData.length - 8, Endian.little);
    final offset = files.length;
    final header = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(8, 8, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, compressed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, encodedName.length, Endian.little);
    files
      ..add(header.buffer.asUint8List())
      ..add(encodedName)
      ..add(compressed);
    final entry = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(10, 8, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, compressed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, encodedName.length, Endian.little)
      ..setUint32(42, offset, Endian.little);
    directory
      ..add(entry.buffer.asUint8List())
      ..add(encodedName);
  }
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, directory.length, Endian.little)
    ..setUint32(16, files.length, Endian.little);
  files
    ..add(directory.takeBytes())
    ..add(end.buffer.asUint8List());
  return files.takeBytes();
}
