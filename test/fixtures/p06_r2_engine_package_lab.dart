// Instala em SQLite e staging temporários os ZIPs locais de ensaio da P06.
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/infrastructure/managed_bundle.dart';
import 'package:mediaflow/services/infrastructure/managed_engine_updates.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (!Platform.isWindows || args.length != 4) {
    stderr.writeln('Uso: host, pasta dos motores, ZIP Deno e ZIP FFmpeg.');
    exitCode = 2;
    return;
  }
  final root = await Directory.systemTemp.createTemp('mf-r2-engines-real-');
  try {
    final host = WindowsProcessRunner(
      launcher: WindowsPath.parse(p.absolute(args[0]), localOnly: true),
    );
    for (final (component, archive) in [
      (UpdateComponent.deno, args[2]),
      (UpdateComponent.ffmpeg, args[3]),
    ]) {
      final profile = await Directory(
        p.join(root.path, component.name),
      ).create();
      stdout.writeln(
        jsonEncode(
          await _install(
            component,
            profile,
            args[1],
            File(p.absolute(archive)),
            host,
          ),
        ),
      );
    }
  } on UpdateFailure catch (error) {
    stderr.writeln('Atualização: ${error.problem.name}');
    exitCode = 1;
  } on ExecutionFailure catch (error) {
    stderr.writeln('Execução: ${error.issue.name}');
    exitCode = 1;
  } catch (error) {
    stderr.writeln('Falha no laboratório: ${error.runtimeType}');
    exitCode = 1;
  } finally {
    await root.delete(recursive: true);
  }
}

Future<Map<String, Object>> _install(
  UpdateComponent component,
  Directory profile,
  String originals,
  File archive,
  ProcessRunner host,
) async {
  final settings = SqliteInfrastructureSettings(p.join(profile.path, 'lab.db'));
  final store = SqliteManagedUpdates(settings.location);
  final engine = EngineManager(host, const WindowsEngineFiles());
  final initial = InfrastructureSettings({
    InfrastructurePath.engineDirectory: WindowsPath.parse(
      p.absolute(originals),
      localOnly: true,
    ),
  });
  final versions = <String>[];
  final files = <EngineKind, String>{};
  for (final kind in component.engines) {
    final member = await engine.inspectEngine(kind, initial);
    _check(member.state == EngineState.available && member.version != null);
    versions.add(member.version!.split('-').first);
    files[kind] = await _digest(File(p.join(originals, kind.executable)));
  }
  final version = versions.toSet().single;
  final release = (
    component: component,
    version: version,
    tag: 'v$version',
    publishedAt: DateTime.utc(2026, 12, 15),
    asset: component.assetFor(version),
    sha256: await _digest(archive),
    size: await archive.length(),
  );
  final runner = _ObservedRunner(host);
  final updates = ManagedEngineUpdates(
    settings,
    store,
    _LocalArchive(archive),
    runner,
    engine,
  );
  final lock = await File(
    p.join(profile.path, 'execution.lock'),
  ).open(mode: FileMode.append);
  try {
    await lock.lock(FileLock.exclusive, 0, 1);
    await updates.installWhileHeld(release, ProcessCancellation(), (_, _) {});
  } finally {
    await lock.close();
  }

  final selected = (await store.selection(component)).active!;
  final bundle = ManagedBundle.decode(component, selected);
  await bundle.withVerified(managedRoot(settings.location), (_) async {});
  for (final member in component.engines) {
    _check(bundle.files[member]!.sha256 == files[member]);
    _check(
      await _digest(File(p.join(originals, member.executable))) ==
          files[member],
    );
  }
  final probes = runner.probes;
  if (component == UpdateComponent.deno) {
    _check(probes.contains('javascript'));
  } else {
    _check(
      probes.containsAll({'h264-aac', 'mp3', 'remux', 'mov-text', 'ffprobe'}),
    );
  }
  return {
    'component': component.name,
    'version': version,
    'fixtureZipSha256': release.sha256,
    'members': {for (final file in files.entries) file.key.name: file.value},
    'probes': probes.toList()..sort(),
    'originFilesPreserved': true,
    'realWindowsProcesses': true,
    'officialNetworkAccess': false,
  };
}

Future<String> _digest(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

void _check(bool condition) {
  if (!condition) throw StateError('Prova do motor inconclusiva');
}

final class _ObservedRunner implements ProcessRunner {
  _ObservedRunner(this.host);

  final ProcessRunner host;
  final probes = <String>{};

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    final result = await host.run(
      request,
      cancellation: cancellation,
      onOutput: onOutput,
    );
    if (result.outcome == ProcessOutcome.exited && result.exitCode == 0) {
      final arguments = request.arguments;
      if (arguments.contains('--cached-only') &&
          result.stdout.trim() == '143') {
        probes.add('javascript');
      }
      if (arguments.contains('libx264') && arguments.contains('aac')) {
        probes.add('h264-aac');
      }
      if (arguments.contains('libmp3lame')) probes.add('mp3');
      if (arguments.contains('copy') && arguments.last.endsWith('remux.mkv')) {
        probes.add('remux');
      }
      if (arguments.contains('mov_text')) probes.add('mov-text');
      if (arguments.contains('-show_entries')) probes.add('ffprobe');
    }
    return result;
  }
}

final class _LocalArchive implements ReleaseSource {
  const _LocalArchive(this.file);

  final File file;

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
    await file.copy(output.path);
  }

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) => throw StateError('Fixture offline de Deno e FFmpeg/FFprobe.');
}
