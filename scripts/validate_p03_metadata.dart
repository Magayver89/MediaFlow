import 'dart:io';

import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';

Future<void> main(List<String> args) async {
  if (args.length < 4 || args.length > 5) {
    stderr.writeln(
      'Uso: validate_p03_metadata <video|playlist> <link autorizado> '
      '<yt-dlp.exe absoluto> <MediaFlowProcessHost.exe absoluto> [deno.exe absoluto]',
    );
    exitCode = 64;
    return;
  }
  try {
    final kind = QueryKind.values.byName(args[0]);
    final link = YoutubeLink.parse(args[1]);
    final runner = WindowsProcessRunner(
      launcher: WindowsPath.parse(args[3], localOnly: true),
    );
    final settings = _Settings(
      InfrastructureSettings({
        InfrastructurePath.ytDlp: WindowsPath.parse(args[2], localOnly: true),
        if (args.length == 5)
          InfrastructurePath.deno: WindowsPath.parse(args[4], localOnly: true),
      }),
    );
    final service = YoutubeMetadataService(
      settings,
      EngineManager(runner, const WindowsEngineFiles()),
      runner,
    );
    final result = await service.query(link, kind, ProcessCancellation());
    final unavailable = result.items
        .where((item) => item.video.availability == Availability.unavailable)
        .length;
    stdout.writeln(
      '${kind.name}: PASS — ${result.items.length} itens, $unavailable indisponíveis.',
    );
  } on QueryFailure catch (error) {
    stderr.writeln('Consulta externa: ${error.problem.name}.');
    exitCode = 2;
  }
}

final class _Settings implements InfrastructureSettingsRepository {
  const _Settings(this.value);
  final InfrastructureSettings value;

  @override
  Future<InfrastructureSettings> load() async => value;

  @override
  Future<void> setPath(InfrastructurePath key, WindowsPath? path) =>
      throw UnsupportedError('Somente leitura.');
}
