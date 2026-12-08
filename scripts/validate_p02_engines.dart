import 'dart:convert';
import 'dart:io';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';

Future<void> main(List<String> args) async {
  if (!Platform.isWindows || args.length != 5) {
    stderr.writeln(
      'Uso: dart run scripts/validate_p02_engines.dart HOST YT_DLP FFMPEG FFPROBE DENO',
    );
    exitCode = 64;
    return;
  }
  final manager = EngineManager(
    WindowsProcessRunner(
      launcher: WindowsPath.parse(args.first, localOnly: true),
    ),
    const WindowsEngineFiles(),
    timeout: const Duration(seconds: 30),
  );
  final statuses = await manager.inspect(
    InfrastructureSettings({
      InfrastructurePath.ytDlp: WindowsPath.parse(args[1], localOnly: true),
      InfrastructurePath.ffmpeg: WindowsPath.parse(args[2], localOnly: true),
      InfrastructurePath.ffprobe: WindowsPath.parse(args[3], localOnly: true),
      InfrastructurePath.deno: WindowsPath.parse(args[4], localOnly: true),
    }),
  );
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert([
      for (final engine in statuses)
        {
          'engine': engine.kind.label,
          'state': engine.state.name,
          'version': engine.version,
        },
    ]),
  );
  if (statuses.any((engine) => engine.state != EngineState.available)) {
    exitCode = 1;
  }
}
