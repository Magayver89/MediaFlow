import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length != 4) {
    stderr.writeln(
      'Informe motores, host, mídia sintética FFV1 1080p/10s e pasta de benchmark vazia.',
    );
    exitCode = 64;
    return;
  }
  WindowsPath local(String path) => WindowsPath.parse(path, localOnly: true);
  final root = Directory(local(args[3]).value);
  if (!await root.exists() || !await root.list().isEmpty) {
    throw StateError('A pasta de benchmark precisa existir e estar vazia.');
  }
  final master = File(local(args[2]).value);
  final ytDlp = local(p.windows.join(args[0], 'yt-dlp.exe'));
  final host = WindowsProcessRunner(launcher: local(args[1]));
  for (final (name, options) in [
    (
      'cpu-medium',
      const ConversionPreferences(
        encoder: VideoEncoder.cpu,
        profile: PerformanceProfile.quality,
      ),
    ),
    ('automatic-balanced', const ConversionPreferences()),
  ]) {
    final fixture = await Directory(p.join(root.path, name)).create();
    final output = await Directory(p.join(fixture.path, 'destino')).create();
    final database = p.join(fixture.path, 'mediaflow.db');
    final settings = SqliteInfrastructureSettings(database);
    await settings.setPath(InfrastructurePath.engineDirectory, local(args[0]));
    await settings.saveConversion(options);
    final runner = _LocalInput(host, ytDlp, master);
    final engines = EngineManager(runner, const WindowsEngineFiles());
    final repo = SqliteExecutionRepository(database);
    final catalog = SqliteCatalogRepository(database);
    final planner = DownloadPlanner(
      catalog,
      const WindowsPlanningPaths(),
      LocalMediaValidation(settings, engines, runner),
    );
    final item = await catalog.saveMetadata(
      CatalogResult([
        (
          position: 1,
          video: const VideoMetadata(
            id: 'aBcDeFg1234',
            title: 'Referência de benchmark',
            availability: Availability.available,
          ),
        ),
      ]),
    );
    final request = PlanningRequest(
      catalog: item,
      destination: local(output.path),
      global: OutputOptions(),
      selected: {1},
    );
    if ((await planner.confirm(
          request,
          await planner.preview(request),
        )).added !=
        1) {
      throw StateError('A tarefa sintética não foi registrada.');
    }
    final id = (await repo.tasks()).single.id;
    final pipeline = ExecutionPipeline(
      repo,
      settings,
      engines,
      runner,
      p.join(fixture.path, 'execution.lock'),
    );
    final stageAt = <String, int>{};
    final encoders = <String>{};
    final stopwatch = Stopwatch()..start();
    final result = (await pipeline.run(
      [id],
      ProcessCancellation(),
      keepOriginal: true,
      onChange: () {},
      onProgress: (progress) {
        stageAt.putIfAbsent(
          progress.stage.name,
          () => stopwatch.elapsedMilliseconds,
        );
        if (progress.conversion case final encoder?) {
          encoders.add(encoder.encoder);
        }
      },
    )).single;
    stopwatch.stop();
    if (result.stage != ExecutionStage.done) {
      throw StateError('Benchmark ${result.issue?.name}.');
    }
    final published = File((await repo.tasks()).single.publishedPath!);
    final hash = Stopwatch()..start();
    await sha256.bind(published.openRead()).single;
    hash.stop();
    stdout.writeln(
      jsonEncode({
        'case': name,
        'totalMs': stopwatch.elapsedMilliseconds,
        'stageStartMs': stageAt,
        'toolElapsedMs': runner.millis,
        'encoders': encoders.toList(),
        'bytes': await published.length(),
        'isolatedSha256ReadMs': hash.elapsedMilliseconds,
        'networkTransfer': false,
        'remoteCover': false,
      }),
    );
  }
}

final class _LocalInput implements ProcessRunner {
  _LocalInput(this.host, this.ytDlp, this.source);
  final ProcessRunner host;
  final WindowsPath ytDlp;
  final File source;
  final millis = <String, int>{};

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    final watch = Stopwatch()..start();
    final args = request.arguments;
    if (request.executable.identity == ytDlp.identity) {
      if (args.contains('--dump-single-json')) {
        final metadata = jsonEncode({
          'id': 'aBcDeFg1234',
          'duration': 10,
          'formats': [
            {
              'format_id': 'fixture',
              'height': 1080,
              'vcodec': 'ffv1',
              'acodec': 'none',
              'filesize': await source.length(),
            },
          ],
        });
        onOutput?.call((channel: OutputChannel.stdout, text: metadata));
        millis['metadataFixture'] = watch.elapsedMilliseconds;
        return ProcessReport(
          ProcessOutcome.exited,
          exitCode: 0,
          stdout: metadata,
        );
      }
      await source.copy(args[args.indexOf('-o') + 1]);
      millis['diskCopyInsteadOfDownload'] = watch.elapsedMilliseconds;
      return const ProcessReport(ProcessOutcome.exited, exitCode: 0);
    }
    final tag = switch (p.basename(request.executable.value).toLowerCase()) {
      'ffprobe.exe' => 'ffprobe',
      'ffmpeg.exe' when args.contains('-metadata') => 'metadataRemux',
      'ffmpeg.exe' when args.contains('-progress') => 'decodeAndEncode',
      _ => 'encoderDiagnosis',
    };
    final result = await host.run(
      request,
      cancellation: cancellation,
      onOutput: onOutput,
    );
    millis.update(
      tag,
      (ms) => ms + watch.elapsedMilliseconds,
      ifAbsent: () => watch.elapsedMilliseconds,
    );
    return result;
  }
}
