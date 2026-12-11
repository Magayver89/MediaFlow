import 'dart:convert';
import 'dart:io';

import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

final class FixtureEngineSettings implements InfrastructureSettingsRepository {
  FixtureEngineSettings({this.directory = r'C:\Fixture'});
  final String directory;
  @override
  Future<InfrastructureSettings> load() async => InfrastructureSettings({
    InfrastructurePath.engineDirectory: WindowsPath.parse(directory),
  });

  @override
  Future<void> setPath(InfrastructurePath key, WindowsPath? value) =>
      throw UnimplementedError();
}

final class FixtureEngineFiles implements EngineFiles {
  @override
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  }) async => (state: EngineState.available, executable: path);
}

final class FixtureMediaRunner implements ProcessRunner {
  final requests = <ProcessRequest>[];
  String? conversionError;
  String convertedContent = 'mídia convertida';
  bool limit = false;
  bool badProbe = false;
  bool partial = false;
  bool separate = false;
  bool emitProgress = false;
  bool hardwareListed = false;
  String? hardwareFailure;
  String nativeExtension = 'mp4';
  bool silent = false;
  bool missingProbedAudio = false;

  List<Map<String, Object>> get formats => [
    if (separate)
      {
        'format_id': '140',
        'vcodec': 'none',
        'acodec': 'mp4a.40.2',
        'ext': 'm4a',
        'protocol': 'https',
        'filesize': 5000,
      },
    {
      'format_id': '18',
      'height': 360,
      'vcodec': 'avc1.42001E',
      'acodec': separate || silent ? 'none' : 'mp4a.40.2',
      'ext': nativeExtension,
      'protocol': 'https',
      'filesize': 5000,
    },
  ];

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    requests.add(request);
    if (cancellation?.isCancelled == true) {
      return const ProcessReport(ProcessOutcome.cancelled);
    }
    final tool = p.basename(request.executable.value);
    final args = request.arguments;
    ProcessReport output(String data) {
      onOutput?.call((channel: OutputChannel.stdout, text: data));
      return ProcessReport(ProcessOutcome.exited, exitCode: 0, stdout: data);
    }

    if (tool == 'yt-dlp.exe' && args.contains('--dump-single-json')) {
      if (limit) {
        return const ProcessReport(
          ProcessOutcome.exited,
          exitCode: 1,
          stderr: 'ERROR: HTTP Error 429',
        );
      }
      return output(
        jsonEncode({
          'id': Uri.parse(args.last).queryParameters['v'],
          'duration': 4,
          'formats': formats,
          'artist': 'Cláudia',
          'album': 'Edição São Paulo',
          'release_year': 2025,
        }),
      );
    }
    if (tool == 'yt-dlp.exe') {
      final file = File(args[args.indexOf('-o') + 1]);
      if (partial) {
        await File('${file.path}.part').writeAsString('parte de origem');
        return const ProcessReport(ProcessOutcome.exited, exitCode: 1);
      }
      await file.writeAsString(
        separate && args[args.indexOf('--format') + 1] == '140'
            ? 'faixa de teste'
            : 'origem de teste',
        flush: true,
      );
      if (emitProgress) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      onOutput?.call((channel: OutputChannel.stdout, text: 'MF_DOWN'));
      onOutput?.call((
        channel: OutputChannel.stdout,
        text: 'LOAD 16|32|NA|4000|1\n',
      ));
      if (cancellation?.isCancelled == true) {
        return const ProcessReport(ProcessOutcome.cancelled);
      }
      return output('');
    }
    if (tool == 'ffmpeg.exe') {
      if (args.contains('-encoders')) {
        return output(
          hardwareListed
              ? ' V..... h264_nvenc fixture\n V..... libx264 fixture\n'
              : '',
        );
      }
      if (hardwareFailure != null &&
          args.contains('h264_nvenc') &&
          !args.contains('lavfi')) {
        await File(args.last).writeAsString('saída parcial');
        return ProcessReport(
          ProcessOutcome.exited,
          exitCode: 1,
          stderr: hardwareFailure!,
        );
      }
      if (conversionError != null) {
        return ProcessReport(
          ProcessOutcome.exited,
          exitCode: 1,
          stderr: conversionError!,
        );
      }
      await File(args.last).writeAsString(convertedContent, flush: true);
      if (emitProgress) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return output(
        'fps=90.1\nspeed=3.00x\nout_time_us=2000000\nprogress=continue\n',
      );
    }
    if (badProbe && args.last.endsWith('midia.mp4')) return output('{}');
    final inputVideo = separate && args.last.endsWith('origem.input');
    final inputAudio = separate && args.last.endsWith('faixa.input');
    return output(
      jsonEncode({
        'format': {
          'format_name': 'mov,mp4',
          'tags': {'major_brand': 'isom'},
          'size': await File(args.last).length(),
          'duration': '4.0',
        },
        'streams': [
          if (!inputAudio)
            {
              'index': 0,
              'codec_type': 'video',
              'codec_name': 'h264',
              'width': 640,
              'height': 360,
              'pix_fmt': 'yuv420p',
              'disposition': {'attached_pic': 0},
            },
          if (!silent &&
              !missingProbedAudio &&
              !inputVideo &&
              !p.basename(args.last).startsWith('probe-'))
            {
              'index': 1,
              'codec_type': 'audio',
              'codec_name': 'aac',
              'bit_rate': '128000',
            },
        ],
      }),
    );
  }
}
