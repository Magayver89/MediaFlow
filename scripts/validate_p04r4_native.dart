import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/catalog/native_output.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/execution/external_media.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    throw ArgumentError('Informe motores, host e pasta vazia.');
  }
  WindowsPath local(String path) => WindowsPath.parse(path, localOnly: true);
  final root = Directory(local(args[2]).value);
  if (!await root.exists() || !await root.list().isEmpty) {
    throw StateError('O diretório de teste precisa existir e estar vazio.');
  }
  WindowsPath file(String name) => local(p.join(root.path, name));
  final ffmpeg = local(p.join(args[0], 'ffmpeg.exe'));
  final ffprobe = local(p.join(args[0], 'ffprobe.exe'));
  final runner = WindowsProcessRunner(launcher: local(args[1]));
  final media = FfMedia(runner);
  final signal = ProcessCancellation();

  Future<void> generate(List<String> arguments) async {
    final result = await runner.run(
      ProcessRequest(
        executable: ffmpeg,
        workingDirectory: local(root.path),
        arguments: ['-nostdin', '-n', '-v', 'error', ...arguments],
        timeout: const Duration(seconds: 60),
      ),
    );
    if (result.outcome != ProcessOutcome.exited || result.exitCode != 0) {
      throw StateError('FFmpeg: ${result.outcome.name} ${result.exitCode}');
    }
  }

  const image = ['-f', 'lavfi', '-i', 'testsrc2=s=320x240:r=24:d=3'];
  const tone = ['-f', 'lavfi', '-i', 'sine=frequency=440:duration=3'];
  final video = {
    'h264': (encoder: 'libx264', extension: 'mp4'),
    'vp9': (encoder: 'libvpx-vp9', extension: 'webm'),
    'av1': (encoder: 'libaom-av1', extension: 'webm'),
  };
  final sources = <String, WindowsPath>{};
  for (final MapEntry(key: codec, value: configuration) in video.entries) {
    final output = file('$codec.${configuration.extension}');
    await generate([
      ...image,
      '-an',
      '-c:v',
      configuration.encoder,
      '-threads',
      '2',
      if (codec == 'av1') ...['-cpu-used', '6'],
      output.value,
    ]);
    sources[codec] = output;
  }
  for (final (codec, encoder, ext) in [
    ('aac', 'aac', 'm4a'),
    ('opus', 'libopus', 'webm'),
  ]) {
    final output = file('$codec.$ext');
    await generate([...tone, '-vn', '-c:a', encoder, output.value]);
    sources[codec] = output;
  }
  Future<(int, String)> measure(WindowsPath output, NativePlan plan) async {
    final media = await FfMedia(runner).inspect(ffprobe, output, signal);
    final result = await File(output.value).stat();
    final validity = validateProbe(
      media.json,
      MediaExpectation(
        format: plan.extension,
        durationMs: 3000,
        height: 240,
        videoCodec: plan.primary.videoCodec,
        audioCodec: plan.audioCodec,
        audio: plan.audioCodec == null
            ? AudioExpectation.absent
            : AudioExpectation.required,
      ),
      diskBytes: result.size,
    );
    if (validity != ArtifactValidity.valid ||
        !await matchesEbmlContainer(output.value, plan.extension)) {
      throw StateError('Validação ${plan.extension}: ${validity.name}');
    }
    return (
      result.size,
      (await sha256.bind(File(output.value).openRead()).first).toString(),
    );
  }

  NativePlan planned(
    String video,
    String? audio,
    String extension, {
    bool combined = false,
  }) {
    final catalog = NativeCatalog.fromYoutube([
      {
        'format_id': 'video',
        'protocol': 'https',
        'ext': extension,
        'height': 240,
        'vcodec': video,
        'acodec': combined ? audio : 'none',
      },
      if (audio != null && !combined)
        {
          'format_id': 'audio',
          'protocol': 'https',
          'ext': audio == 'aac' ? 'm4a' : 'webm',
          'vcodec': 'none',
          'acodec': audio,
        },
    ]);
    return chooseNative(VideoQuality.original, catalog)!;
  }

  final results = <Map<String, Object?>>[];
  for (final (v, a, ext) in [
    ('h264', 'aac', 'mp4'),
    ('vp9', 'opus', 'webm'),
    ('av1', 'opus', 'webm'),
    ('h264', 'opus', 'mkv'),
  ]) {
    final plan = planned(v, a, video[v]!.extension);
    if (plan.extension != ext) {
      throw StateError('Contêiner previsto: ${plan.extension}');
    }
    final input = sources[v]!;
    final audio = sources[a]!;
    final sourceVideo = await media.inspect(ffprobe, input, signal);
    final sourceAudio = await media.inspect(ffprobe, audio, signal);
    final output = file('$v-$a.$ext');
    final clock = Stopwatch()..start();
    await media.joinNative(
      ffmpeg,
      plan,
      input,
      sourceVideo,
      audio,
      sourceAudio,
      output,
      signal,
      (_) {},
    );
    clock.stop();
    final (bytes, digest) = await measure(output, plan);
    results.add({
      'video': v,
      'audio': a,
      'extension': ext,
      'streamCopy': true,
      'elapsedMs': clock.elapsedMilliseconds,
      'bytes': bytes,
      'sha256': digest,
    });
  }
  for (final (v, a, ext) in [('h264', 'aac', 'mp4'), ('vp9', 'opus', 'webm')]) {
    final plan = planned(v, a, ext, combined: true);
    final fixture = file('$v-$a.$ext');
    final copy = file('$v-unico.$ext');
    final clock = Stopwatch()..start();
    await File(fixture.value).copy(copy.value);
    clock.stop();
    final (bytes, digest) = await measure(copy, plan);
    final (_, expected) = await measure(fixture, plan);
    if (digest != expected) {
      throw StateError('Os bytes do contêiner $ext foram alterados.');
    }
    results.add({
      'video': v,
      'audio': a,
      'extension': ext,
      'streamCopy': false,
      'elapsedMs': clock.elapsedMilliseconds,
      'bytes': bytes,
      'sha256': digest,
      'fixtureSha256': expected,
    });
  }
  final silent = planned('vp9', null, 'webm');
  await measure(sources['vp9']!, silent);
  final baseline = file('baseline.mp4');
  final baselineClock = Stopwatch()..start();
  await generate([
    '-i',
    file('h264-aac.mp4').value,
    '-c:v',
    'libx264',
    '-preset',
    'medium',
    '-crf',
    '18',
    '-c:a',
    'aac',
    baseline.value,
  ]);
  baselineClock.stop();
  final (baselineBytes, _) = await measure(
    baseline,
    planned('h264', 'aac', 'mp4', combined: true),
  );
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'fixture': {'seconds': 3, 'width': 320, 'height': 240, 'fps': 24},
      'baselineMp4Medium': {
        'elapsedMs': baselineClock.elapsedMilliseconds,
        'bytes': baselineBytes,
      },
      'silentVideo': 'verified',
      'cases': results,
    }),
  );
}
