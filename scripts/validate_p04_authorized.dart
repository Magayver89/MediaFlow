import 'dart:convert';
import 'dart:io';

import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length < 4 ||
      args.length > 5 ||
      (args.length == 5 && args[4] != 'mp3')) {
    stderr.writeln(
      'Passe URL autorizada, diretório de motores, host, diretório vazio e opcionalmente mp3.',
    );
    exitCode = 64;
    return;
  }
  try {
    final link = YoutubeLink.parse(args[0]);
    if (link.isMixed || link.videoId == null) {
      throw const LinkFailure(LinkProblem.invalid);
    }
    final root = Directory(WindowsPath.parse(args[3], localOnly: true).value);
    if (!await root.exists() || !await root.list().isEmpty) {
      throw StateError('O diretório de teste deve existir e estar vazio.');
    }
    final destination = await Directory(p.join(root.path, 'destino')).create();
    final database = p.join(root.path, 'mediaflow.db');
    final settings = SqliteInfrastructureSettings(database);
    await settings.setPath(
      InfrastructurePath.engineDirectory,
      WindowsPath.parse(args[1], localOnly: true),
    );
    final runner = _TransferAudit(
      WindowsProcessRunner(
        launcher: WindowsPath.parse(args[2], localOnly: true),
      ),
    );
    final engines = EngineManager(runner, const WindowsEngineFiles());
    final metadata = YoutubeMetadataService(settings, engines, runner);
    final catalog = SqliteCatalogRepository(database);
    final signal = ProcessCancellation();
    final found = await catalog.saveMetadata(
      await metadata.query(link, QueryKind.video, signal),
    );
    final planner = DownloadPlanner(
      catalog,
      const WindowsPlanningPaths(),
      LocalMediaValidation(settings, engines, runner),
    );
    final batch = PlanningRequest(
      catalog: found,
      destination: WindowsPath.parse(destination.path),
      global: OutputOptions(
        profile: args.length == 5
            ? OutputProfile.audio(192)
            : const OutputProfile.video(VideoQuality.low),
      ),
      selected: {1},
    );
    final registered = await planner.confirm(
      batch,
      await planner.preview(batch),
    );
    if (registered.added != 1) {
      throw StateError('O plano isolado não pôde ser registrado.');
    }
    final repo = SqliteExecutionRepository(database);
    final job = (await repo.tasks()).single;
    final pipeline = ExecutionPipeline(
      repo,
      settings,
      engines,
      runner,
      p.join(root.path, 'execution.lock'),
    );
    final stages = <String>{};
    final results = await pipeline.run(
      [job.id],
      signal,
      keepOriginal: true,
      onChange: () {},
      onProgress: (progress) {
        if (stages.add(progress.stage.name)) {
          stdout.writeln(progress.stage.name);
        }
      },
    );
    final result = results.single;
    final now = (await repo.tasks()).single;
    stdout.writeln(
      jsonEncode({
        'stage': result.stage.name,
        'issue': result.issue?.name,
        'detail': now.detail,
        'height': now.height,
        'bitrate': now.bitrate,
        'warnings': now.warnings,
        'sourceTransfers': runner.transfers,
        'audioOnly':
            stages.contains(ExecutionStage.downloadingAudio.name) &&
            !stages.contains(ExecutionStage.downloadingVideo.name),
      }),
    );
    if (result.stage != ExecutionStage.done) exitCode = 1;
  } on QueryFailure catch (failure) {
    stdout.writeln(
      jsonEncode({'stage': 'metadata', 'issue': failure.problem.name}),
    );
    exitCode = 1;
  } on ExecutionFailure catch (failure) {
    stdout.writeln(
      jsonEncode({
        'stage': 'execution',
        'issue': failure.issue.name,
        'detail': failure.detail,
      }),
    );
    exitCode = 1;
  }
}

final class _TransferAudit implements ProcessRunner {
  _TransferAudit(this._delegate);
  final ProcessRunner _delegate;
  int transfers = 0;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) {
    if (p.basename(request.executable.value).toLowerCase() == 'yt-dlp.exe' &&
        request.arguments.contains('--format')) {
      transfers++;
    }
    return _delegate.run(
      request,
      cancellation: cancellation,
      onOutput: onOutput,
    );
  }
}
