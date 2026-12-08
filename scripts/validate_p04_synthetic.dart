import 'dart:convert';
import 'dart:io';

import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/execution/external_media.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln(
      'Informe o diretório de motores, o host e um diretório de teste vazio.',
    );
    exitCode = 64;
    return;
  }
  WindowsPath local(String s) => WindowsPath.parse(s, localOnly: true);
  final root = Directory(local(args[2]).value);
  if (!await root.exists() || !await root.list().isEmpty) {
    throw StateError('O diretório de teste deve existir e estar vazio.');
  }
  WindowsPath file(String s) => local(p.join(root.path, s));
  final ffmpeg = local(p.join(args[0], 'ffmpeg.exe'));
  final ffprobe = local(p.join(args[0], 'ffprobe.exe'));
  final runner = WindowsProcessRunner(launcher: local(args[1]));
  final media = FfMedia(runner);
  final signal = ProcessCancellation();

  Future<String> invoke(WindowsPath engine, List<String> arguments) async {
    final result = await runner.run(
      ProcessRequest(
        executable: engine,
        workingDirectory: local(root.path),
        arguments: arguments,
        timeout: const Duration(seconds: 30),
      ),
    );
    if (result.outcome != ProcessOutcome.exited || result.exitCode != 0) {
      throw StateError(
        '${p.basename(engine.value)}: ${result.outcome.name} ${result.exitCode}',
      );
    }
    return result.stdout;
  }

  Future<void> fixture(String name, List<String> commands) async {
    await invoke(ffmpeg, [
      '-nostdin',
      '-n',
      '-v',
      'error',
      ...commands,
      file(name).value,
    ]);
  }

  await fixture('AV.mp4', [
    '-f',
    'lavfi',
    '-i',
    'testsrc2=s=320x240:r=24:d=3',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=440:duration=3',
    '-c:v',
    'libx264',
    '-pix_fmt',
    'yuv420p',
    '-c:a',
    'aac',
  ]);
  await fixture('VP9.webm', [
    '-f',
    'lavfi',
    '-i',
    'testsrc2=s=320x240:r=24:d=3',
    '-an',
    '-c:v',
    'libvpx-vp9',
  ]);
  await fixture('faixa.wav', [
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=440:duration=3',
  ]);
  await fixture('capa.jpg', [
    '-f',
    'lavfi',
    '-i',
    'color=blue:s=96x96',
    '-frames:v',
    '1',
    '-threads',
    '1',
  ]);

  ExecutionPlan plan(OutputProfile profile, WindowsPath output) =>
      ExecutionPlan(
        id: 1,
        videoId: 'aBcDeFg1234',
        title: 'Canção São João',
        profile: profile,
        directory: local(root.path),
        directoryKey: local(root.path).identity,
        file: output,
        fileKey: output.identity,
        playlistId: null,
        subtitlesPending: false,
      );

  Future<void> verify(
    String name,
    OutputProfile profile,
    String input, {
    String? companion,
    required bool audio,
    bool cover = false,
  }) async {
    final output = file('$name.${profile.format}');
    final inputPath = file(input);
    final extra = companion == null ? null : file(companion);
    final progress = <double>[];
    await media.convert(
      ffmpeg,
      plan(profile, output),
      inputPath,
      await media.inspect(ffprobe, inputPath, signal),
      extra,
      extra == null ? null : await media.inspect(ffprobe, extra, signal),
      output,
      signal,
      (counters) {
        if (counters.fraction case final value?) progress.add(value);
      },
    );
    if (progress.isEmpty) {
      throw StateError('FFmpeg não emitiu progresso em $name.');
    }
    final written = cover ? file('com-capa.${profile.format}') : output;
    if (cover) {
      await media.decorate(
        ffmpeg,
        plan(profile, output),
        output,
        file('capa.jpg'),
        (
          title: 'Canção São João',
          artist: 'Cláudia',
          album: 'Edição Açúcar',
          year: '2025',
          cover: null,
        ),
        written,
        signal,
        3000,
      );
      final tags =
          jsonDecode(
                await invoke(ffprobe, [
                  '-v',
                  'error',
                  '-show_entries',
                  'format_tags:stream_disposition=attached_pic',
                  '-of',
                  'json',
                  written.value,
                ]),
              )
              as Map;
      final embedded = (tags['streams'] as List).any(
        (s) => s['disposition']['attached_pic'] == 1,
      );
      final actual = tags['format']['tags'] as Map;
      if (!embedded ||
          actual['title'] != 'Canção São João' ||
          actual['artist'] != 'Cláudia' ||
          actual['album'] != 'Edição Açúcar' ||
          actual['date'] != '2025') {
        throw StateError('Capa ou metadados divergentes em $name.');
      }
    }
    final found = await media.inspect(ffprobe, written, signal);
    final video = profile.format == 'mp4';
    final declared = MediaExpectation(
      format: profile.format,
      height: video ? 240 : null,
      videoCodec: video ? 'h264' : null,
      durationMs: 3000,
      audio: audio ? AudioExpectation.required : AudioExpectation.absent,
      audioCodec: audio ? (video ? 'aac' : 'mp3') : null,
      bitrateKbps: profile.bitrate,
    );
    if (validateProbe(
              found.json,
              declared,
              diskBytes: await File(written.value).length(),
            ) !=
            ArtifactValidity.valid ||
        (profile.bitrate != null && found.audio?.bitrate != profile.bitrate)) {
      throw StateError('FFprobe não confirmou $name.');
    }
    stdout.writeln(
      jsonEncode({
        'case': name,
        'height': found.video?.height,
        'audioCodec': found.audio?.codec,
        'bitrate': found.audio?.bitrate,
        'durationMs': found.durationMs,
        'coverAndUnicodeTags': cover,
      }),
    );
  }

  const video = OutputProfile.video(VideoQuality.low);
  await verify('remux', video, 'AV.mp4', audio: true, cover: true);
  await verify('recodificacao-muda', video, 'VP9.webm', audio: false);
  await verify(
    'faixas-separadas',
    video,
    'VP9.webm',
    companion: 'faixa.wav',
    audio: true,
  );
  for (final rate in [320, 192, 128, 224, 144, 8]) {
    await verify(
      'mp3-$rate',
      OutputProfile.audio(rate),
      'faixa.wav',
      audio: true,
      cover: rate == 192,
    );
  }
  final origin = file('faixa.wav');
  final rejected = file('incompativel.mp3');
  try {
    await media.convert(
      ffmpeg,
      plan(OutputProfile.audio(225), rejected),
      origin,
      await media.inspect(ffprobe, origin, signal),
      null,
      null,
      rejected,
      signal,
      (_) {},
    );
    throw StateError('Uma taxa incompatível foi aceita.');
  } on ExecutionFailure catch (failure) {
    if (failure.issue != ExecutionIssue.unsupportedBitrate ||
        await File(rejected.value).exists() ||
        !await File(origin.value).exists()) {
      rethrow;
    }
    stdout.writeln(
      jsonEncode({'case': 'mp3-225-rejeitado', 'origemPreservada': true}),
    );
  }
}
