import 'dart:convert';
import 'dart:io';

import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/services/execution/encoder_diagnostics.dart';
import 'package:mediaflow/services/execution/encoder_selection.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln(
      'Informe o diretório de motores, o host Windows e uma pasta vazia para o benchmark.',
    );
    exitCode = 64;
    return;
  }
  WindowsPath local(String path) => WindowsPath.parse(path, localOnly: true);
  final directory = Directory(local(args[2]).value);
  if (!await directory.exists() || !await directory.list().isEmpty) {
    throw StateError('A pasta de benchmark precisa existir e estar vazia.');
  }
  final ffmpeg = local(p.join(args[0], 'ffmpeg.exe'));
  final ffprobe = local(p.join(args[0], 'ffprobe.exe'));
  final runner = WindowsProcessRunner(launcher: local(args[1]));
  final signal = ProcessCancellation();
  final capability = await EncoderDiagnostics(
    runner,
  ).inspect(ffmpeg, ffprobe, signal, width: 1920, height: 1080);
  void emit(Map<String, Object?> result) => stdout.writeln(jsonEncode(result));
  emit({
    'adapterInventory': capability.inventoryAvailable,
    'adapters': [
      for (final gpu in capability.adapters)
        {
          'vendor': gpu.vendor,
          'model': gpu.model,
          'driver': gpu.driver,
          'kind': gpu.kind,
        },
    ],
    'diagnostics': [
      for (final result in capability.encoders)
        {
          'encoder': result.candidate.codec,
          'adapter': result.candidate.label,
          'state': result.status.name,
          'reason': result.detail,
          'probeMs': result.elapsedMs,
        },
    ],
  });

  Future<ProcessReport> invoke(WindowsPath exe, List<String> parameters) async {
    final result = await runner.run(
      ProcessRequest(
        executable: exe,
        workingDirectory: local(directory.path),
        arguments: parameters,
        timeout: const Duration(minutes: 12),
        outputLimit: 192 * 1024,
      ),
    );
    if (result.exitCode != 0) {
      throw StateError(
        '${p.basename(exe.value)} falhou (${result.diagnostic}).',
      );
    }
    return result;
  }

  String artifact(String name) => p.join(directory.path, name);
  const quiet = ['-hide_banner', '-nostdin', '-loglevel', 'error', '-n'];
  const input = 'testsrc2=s=1920x1080:r=30';
  final source = artifact('referencia.mkv');
  await invoke(ffmpeg, [
    ...quiet,
    '-f',
    'lavfi',
    '-i',
    input,
    '-t',
    '10',
    '-an',
    '-c:v',
    'ffv1',
    source,
  ]);

  Future<void> sample(
    String test,
    List<String> configuration, {
    List<String> setup = const [],
    String? fixture,
    String? reference,
    String? additional,
  }) async {
    final output = artifact('$test.mp4');
    final command = [
      '-hide_banner',
      '-nostdin',
      '-n',
      '-loglevel',
      'info',
      '-benchmark',
      '-progress',
      'pipe:1',
      ...setup,
      '-i',
      fixture ?? source,
      if (additional != null) ...['-i', additional],
      '-map',
      '0:v:0',
      if (additional != null) ...['-map', '1:a:0', '-c:a', 'aac'],
      if (additional == null) '-an',
      ...configuration,
      '-movflags',
      '+faststart',
      output,
    ];
    final wall = Stopwatch()..start();
    final encoded = await invoke(ffmpeg, command);
    wall.stop();
    String? last(String keyword) => RegExp(
      '^$keyword=(.+)\$',
      multiLine: true,
    ).allMatches(encoded.stdout).lastOrNull?.group(1)?.trim();
    double? bench(String label) => double.tryParse(
      RegExp('$label=([\\d.]+)s').firstMatch(encoded.stderr)?.group(1) ?? '',
    );
    final probed =
        jsonDecode(
              (await invoke(ffprobe, [
                '-v',
                'error',
                '-of',
                'json',
                '-show_entries',
                'format=format_name,duration,size:stream=codec_name,codec_type,width,height,pix_fmt',
                output,
              ])).stdout,
            )
            as Map;
    final streams = (probed['streams'] as List).cast<Map>();
    if (streams.first['codec_name'] != 'h264' ||
        streams.first['pix_fmt'] != 'yuv420p' ||
        (additional != null && !streams.any((s) => s['codec_name'] == 'aac'))) {
      throw StateError('Formato inesperado em $test.');
    }
    final playback = Stopwatch()..start();
    await invoke(ffmpeg, [...quiet, '-i', output, '-f', 'null', '-']);
    playback.stop();
    final analysis = reference == null
        ? null
        : await invoke(ffmpeg, [
            '-hide_banner',
            '-nostdin',
            '-i',
            output,
            '-i',
            reference,
            '-lavfi',
            '[0:v]split[a][c];[1:v]split[b][d];[a][b]ssim[s];[c][d]psnr[p]',
            '-map',
            '[s]',
            '-map',
            '[p]',
            '-an',
            '-f',
            'null',
            '-',
          ]);
    emit({
      'case': test,
      'input': fixture == null ? 'FFV1 1080p' : p.basename(fixture),
      'width': streams.first['width'],
      'height': streams.first['height'],
      'audio': streams
          .where((s) => s['codec_type'] == 'audio')
          .map((s) => s['codec_name'])
          .toList(),
      'duration': probed['format']['duration'],
      'bytes': await File(output).length(),
      'wallMs': wall.elapsedMilliseconds,
      'fps': double.tryParse(last('fps') ?? ''),
      'speed': last('speed'),
      'userSeconds': bench('utime'),
      'systemSeconds': bench('stime'),
      'maxRssKiB': int.tryParse(
        RegExp(r'maxrss=(\d+)KiB').firstMatch(encoded.stderr)?.group(1) ?? '',
      ),
      'fullDecodeMs': playback.elapsedMilliseconds,
      'ssim': double.tryParse(
        RegExp(r'All:([\d.]+)').firstMatch(analysis?.stderr ?? '')?.group(1) ??
            '',
      ),
      'psnr': double.tryParse(
        RegExp(
              r'average:([\d.]+)',
            ).firstMatch(analysis?.stderr ?? '')?.group(1) ??
            '',
      ),
    });
  }

  const cpu = EncoderCandidate(VideoEncoder.cpu);
  await sample(
    'cpu-medium',
    cpu.options(PerformanceProfile.quality),
    reference: source,
  );
  await sample(
    'cpu-fast',
    cpu.options(PerformanceProfile.balanced),
    reference: source,
  );
  await sample(
    'cpu-veryfast',
    cpu.options(PerformanceProfile.fast),
    reference: source,
  );
  await sample('remux', ['-c:v', 'copy'], fixture: artifact('cpu-medium.mp4'));
  for (final probe in capability.encoders.where(
    (p) => p.status == EncoderStatus.available && p.candidate.hardware,
  )) {
    final encoder = probe.candidate;
    final name = '${encoder.encoder.name}-${encoder.index ?? 0}';
    await sample(
      name,
      encoder.options(PerformanceProfile.balanced),
      setup: encoder.inputOptions,
      reference: source,
    );
    if (encoder.encoder == VideoEncoder.qsv) {
      final long = artifact('sustentado.mp4');
      await invoke(ffmpeg, [
        ...quiet,
        '-stream_loop',
        '11',
        '-i',
        artifact('cpu-medium.mp4'),
        '-c',
        'copy',
        '-t',
        '120',
        long,
      ]);
      await sample(
        'sustentado-$name',
        encoder.options(PerformanceProfile.balanced),
        setup: encoder.inputOptions,
        fixture: long,
      );
    }
    for (final (codec, audio) in [('vp9', 'aac'), ('av1', 'opus')]) {
      final testVideo = artifact('$codec.mkv');
      final testAudio = artifact('$audio.mka');
      if (!File(testVideo).existsSync()) {
        await invoke(ffmpeg, [
          ...quiet,
          '-f',
          'lavfi',
          '-i',
          'testsrc2=s=854x480:r=30',
          '-t',
          '4',
          '-an',
          '-c:v',
          codec == 'vp9' ? 'libvpx-vp9' : 'libaom-av1',
          if (codec == 'av1') ...['-cpu-used', '8'],
          testVideo,
        ]);
        await invoke(ffmpeg, [
          ...quiet,
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=440:duration=4',
          '-c:a',
          audio == 'aac' ? 'aac' : 'libopus',
          testAudio,
        ]);
      }
      await sample(
        '$codec-$audio-$name',
        encoder.options(PerformanceProfile.balanced),
        setup: encoder.inputOptions,
        fixture: testVideo,
        additional: testAudio,
      );
    }
  }
}
