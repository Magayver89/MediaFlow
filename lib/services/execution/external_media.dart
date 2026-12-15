import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/native_output.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/subtitle_selection.dart';
import '../../domain/catalog/youtube_link.dart';
import '../../domain/execution/execution.dart';
import '../../domain/execution/partial_transfer.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../catalog/local_media_validation.dart';
import '../catalog/youtube_metadata_service.dart';
import '../engines/engine_manager.dart';
import '../infrastructure/youtube_access.dart';
import '../process/process_runner.dart';
import 'source_selection.dart';
import 'encoder_selection.dart';
import 'verified_partial_transfer.dart';

typedef MediaCounters = ({
  int? bytes,
  int? total,
  double? speed,
  int? eta,
  double? fraction,
  double? fps,
  double? realtime,
  int? elapsedSeconds,
});
typedef MediaMetadata = ({
  String title,
  String? artist,
  String? album,
  String? year,
  Uri? cover,
});
typedef SourceCatalog = ({
  List<SourceFormat> formats,
  NativeCatalog? native,
  int? durationMs,
  Map<String, RemoteRepresentation> direct,
  MediaMetadata metadata,
});

final class ExecutionEngines {
  const ExecutionEngines(this.ffprobe, this.ffmpeg, this.ytDlp, this.deno);
  final WindowsPath ffprobe;
  final WindowsPath? ffmpeg;
  final WindowsPath? ytDlp;
  final WindowsPath? deno;

  static Future<ExecutionEngines> resolve(
    EngineManager manager,
    InfrastructureSettings settings, {
    required bool reuse,
    bool offline = false,
    bool needsFfmpeg = true,
  }) async {
    Future<WindowsPath> requiredEngine(EngineKind kind) async {
      final probe = await manager.resolveEngine(kind, settings);
      return probe.executable ??
          (throw ExecutionFailure(ExecutionIssue.missingEngine, kind.label));
    }

    return ExecutionEngines(
      await requiredEngine(EngineKind.ffprobe),
      reuse || !needsFfmpeg ? null : await requiredEngine(EngineKind.ffmpeg),
      reuse || offline ? null : await requiredEngine(EngineKind.ytDlp),
      reuse || offline
          ? null
          : (await manager.resolveEngine(EngineKind.deno, settings)).executable,
    );
  }
}

final class YtDlpTransfer {
  const YtDlpTransfer(this._runner, {this.session});
  final ProcessRunner _runner;
  final AccessSession? session;

  Future<ProcessReport> _run(
    ProcessRequest request, {
    required ProcessCancellation cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    try {
      final access = session;
      return access == null
          ? await _runner.run(
              request,
              cancellation: cancellation,
              onOutput: onOutput,
            )
          : await access.run(
              _runner,
              request,
              cancellation: cancellation,
              onOutput: onOutput,
            );
    } on AccessFailure catch (error) {
      throw ExecutionFailure(
        error.problem == AccessProblem.changed
            ? ExecutionIssue.accessSourceChanged
            : ExecutionIssue.authentication,
        error.problem.label,
      );
    }
  }

  List<String> _base(WindowsPath? deno) => [
    '--ignore-config',
    '--no-plugin-dirs',
    '--no-config-locations',
    '--no-remote-components',
    '--no-js-runtimes',
    '--no-cache-dir',
    if (deno != null) ...['--js-runtimes', 'deno:${deno.value}'],
    '--no-playlist',
    '--encoding',
    'utf-8',
    '--no-color',
    '--socket-timeout',
    '20',
    '--retries',
    '0',
    '--extractor-retries',
    '0',
    '--fragment-retries',
    '0',
  ];

  Uri _target(ExecutionPlan plan) => YoutubeLink.parse(
    'https://www.youtube.com/watch?v=${plan.videoId}',
  ).target(QueryKind.video);

  Future<SourceCatalog> query(
    ExecutionEngines engines,
    ExecutionPlan plan,
    ProcessCancellation signal,
  ) async {
    final output = StringBuffer();
    final limit = ProcessCancellation();
    final disconnect = signal.listen(limit.cancel);
    var oversized = false;
    final ProcessReport report;
    try {
      report = await _run(
        ProcessRequest(
          executable: engines.ytDlp!,
          dependencies: [?engines.deno],
          workingDirectory: _parent(engines.ytDlp!),
          arguments: [
            ..._base(engines.deno),
            '--simulate',
            '--skip-download',
            '--dump-single-json',
            '--',
            _target(plan).toString(),
          ],
          timeout: const Duration(minutes: 2),
        ),
        cancellation: limit,
        onOutput: (chunk) {
          if (chunk.channel != OutputChannel.stdout || oversized) return;
          if (output.length + chunk.text.length > 12 * 1024 * 1024) {
            oversized = true;
            limit.cancel();
            return;
          }
          output.write(chunk.text);
        },
      );
    } finally {
      disconnect();
    }
    if (!signal.isCancelled && oversized) {
      throw const ExecutionFailure(ExecutionIssue.validation);
    }
    _requireSuccess(report, ExecutionIssue.interrupted, youtube: true);
    try {
      final value = jsonDecode(output.toString());
      if (value is! Map || value['id'] != plan.videoId) {
        throw const FormatException();
      }
      final formats = parseSourceFormats(value['formats']);
      final seconds = _scalar(value['duration']);
      final date = _metadataText(
        value['release_year'] ?? value['release_date'],
      );
      return (
        formats: formats,
        direct: session?.authenticated == true
            ? const <String, RemoteRepresentation>{}
            : directRepresentations(value['formats']),
        native: value['is_live'] == true
            ? NativeCatalog(const [], hasAudio: true)
            : NativeCatalog.fromYoutube(value['formats']),
        durationMs: seconds != null && seconds > 0
            ? (seconds * 1000).round()
            : null,
        metadata: (
          title: plan.title,
          artist: _metadataText(value['artist']),
          album: _metadataText(value['album']),
          year: date != null && RegExp(r'^\d{4}(?:\d{4})?$').hasMatch(date)
              ? date.substring(0, 4)
              : null,
          cover: session?.authenticated == true
              ? null
              : _thumbnail(value['thumbnail']),
        ),
      );
    } on FormatException {
      throw const ExecutionFailure(ExecutionIssue.validation);
    }
  }

  Future<void> download(
    ExecutionEngines engines,
    ExecutionPlan plan,
    SourceFormat format,
    WindowsPath output,
    ProcessCancellation signal,
    void Function(MediaCounters) progress,
  ) async {
    if (await FileSystemEntity.type(output.value, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw const ExecutionFailure(ExecutionIssue.conflict);
    }
    final lines = _Lines((line) {
      if (!line.startsWith('MF_DOWNLOAD ')) return;
      final fields = line.substring(12).split('|');
      if (fields.length != 5) return;
      final done = int.tryParse(fields[0]);
      final total = int.tryParse(fields[1]) ?? int.tryParse(fields[2]);
      progress((
        bytes: done,
        total: total,
        speed: _scalar(fields[3]),
        eta: int.tryParse(fields[4]),
        fraction: done != null && total != null && total > 0
            ? done / total
            : null,
        fps: null,
        realtime: null,
        elapsedSeconds: null,
      ));
    });
    final report = await _run(
      ProcessRequest(
        executable: engines.ytDlp!,
        dependencies: [?engines.deno],
        workingDirectory: _parent(output),
        arguments: [
          ..._base(engines.deno),
          '--no-mtime',
          '--no-overwrites',
          '--no-continue',
          if (plan.native != null) ...['--fixup', 'never'],
          '--concurrent-fragments',
          '2',
          '--newline',
          '--progress',
          '--progress-template',
          'download:MF_DOWNLOAD %(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s',
          '--format',
          format.id,
          '-o',
          output.value,
          '--',
          _target(plan).toString(),
        ],
        timeout: const Duration(minutes: 30),
      ),
      cancellation: signal,
      onOutput: lines.consume,
    );
    _requireSuccess(report, ExecutionIssue.interrupted, youtube: true);
    if (await FileSystemEntity.type(output.value, followLinks: false) !=
            FileSystemEntityType.file ||
        await File(output.value).length() <= 0 ||
        await File('${output.value}.part').exists()) {
      throw const ExecutionFailure(ExecutionIssue.interrupted);
    }
  }

  Future<void> subtitle(
    WindowsPath executable,
    WindowsPath? deno,
    String videoId,
    SubtitleTrack track,
    WindowsPath directory,
    ProcessCancellation signal,
  ) async {
    if (!YoutubeLink.validVideoId(videoId) ||
        !validSubtitleLanguage(track.language)) {
      throw const ExecutionFailure(ExecutionIssue.validation);
    }
    final target = YoutubeLink.parse(
      'https://www.youtube.com/watch?v=$videoId',
    );
    final report = await _run(
      ProcessRequest(
        executable: executable,
        workingDirectory: directory,
        dependencies: [?deno],
        arguments: [
          ..._base(deno),
          '--skip-download',
          '--no-overwrites',
          if (track.automatic) ...[
            '--no-write-subs',
            '--write-auto-subs',
          ] else ...[
            '--no-write-auto-subs',
            '--write-subs',
          ],
          '--sub-langs',
          '^${RegExp.escape(track.language)}\$',
          '--sub-format',
          'vtt',
          '--paths',
          'home:${directory.value}',
          '--paths',
          'subtitle:${directory.value}',
          '--output',
          'subtitle:legenda.%(ext)s',
          '--',
          target.target(QueryKind.video).toString(),
        ],
        timeout: const Duration(minutes: 2),
      ),
      cancellation: signal,
    );
    _requireSuccess(report, ExecutionIssue.validation, youtube: true);
  }
}

typedef ProbedStream = ({
  int index,
  String codec,
  int? height,
  int? width,
  int? bitrate,
  String? pixelFormat,
});
typedef ProbedMedia = ({
  String json,
  int durationMs,
  ProbedStream? video,
  ProbedStream? audio,
});

final class FfMedia {
  const FfMedia(this._runner);
  final ProcessRunner _runner;

  Future<ProbedMedia> inspect(
    WindowsPath ffprobe,
    WindowsPath file,
    ProcessCancellation signal,
  ) async {
    final report = await _runner.run(
      ProcessRequest(
        executable: ffprobe,
        workingDirectory: _parent(file),
        arguments: [
          '-v',
          'error',
          '-protocol_whitelist',
          'file',
          '-show_entries',
          '${mediaProbeEntries.replaceFirst("stream=codec_type", "stream=index,pix_fmt,codec_type")}:stream_tags=language,handler_name',
          '-of',
          'json',
          '-i',
          file.value,
        ],
        timeout: const Duration(seconds: 25),
      ),
      cancellation: signal,
    );
    _requireSuccess(report, ExecutionIssue.validation);
    if (report.truncated) {
      throw const ExecutionFailure(ExecutionIssue.validation);
    }
    try {
      final root = jsonDecode(report.stdout);
      if (root is! Map || root['format'] is! Map || root['streams'] is! List) {
        throw const FormatException();
      }
      final format = root['format'] as Map;
      final streams = root['streams'] as List;
      final duration = _scalar(format['duration']);
      if (duration == null || duration <= 0) throw const FormatException();
      ProbedStream? video;
      ProbedStream? audio;
      for (final s in streams.whereType<Map>()) {
        if (s['index'] is! int || s['codec_name'] is! String) continue;
        final rate = _scalar(s['bit_rate']);
        final stream = (
          index: s['index'] as int,
          codec: s['codec_name'] as String,
          height: s['height'] is int ? s['height'] as int : null,
          width: s['width'] is int ? s['width'] as int : null,
          bitrate: rate == null ? null : (rate / 1000).round(),
          pixelFormat: s['pix_fmt'] is String ? s['pix_fmt'] as String : null,
        );
        if (s['codec_type'] == 'video' &&
            s['disposition'] is Map &&
            s['disposition']['attached_pic'] == 0) {
          video ??= stream;
        }
        if (s['codec_type'] == 'audio') audio ??= stream;
      }
      return (
        json: report.stdout,
        durationMs: (duration * 1000).round(),
        video: video,
        audio: audio,
      );
    } on FormatException {
      throw const ExecutionFailure(ExecutionIssue.validation);
    }
  }

  bool canCopyVideo(ProbedMedia source, ConversionPreferences preferences) =>
      preferences.preferRemux &&
      source.video?.codec == 'h264' &&
      {'yuv420p', 'yuvj420p'}.contains(source.video?.pixelFormat);

  Future<void> joinNative(
    WindowsPath ffmpeg,
    NativePlan plan,
    WindowsPath input,
    ProbedMedia video,
    WindowsPath audio,
    ProbedMedia companion,
    WindowsPath output,
    ProcessCancellation signal,
    void Function(MediaCounters) progress,
  ) => _ffmpeg(
    ffmpeg,
    output,
    [
      '-protocol_whitelist',
      'file',
      '-i',
      input.value,
      '-protocol_whitelist',
      'file',
      '-i',
      audio.value,
      '-map',
      '0:${video.video!.index}',
      '-map',
      '1:${companion.audio!.index}',
      '-c:v',
      'copy',
      '-c:a',
      'copy',
      '-f',
      plan.extension == 'mkv' ? 'matroska' : plan.extension,
    ],
    signal,
    video.durationMs,
    progress,
    preserveMetadata: true,
  );

  Future<void> convert(
    WindowsPath ffmpeg,
    ExecutionPlan plan,
    WindowsPath input,
    ProbedMedia primary,
    WindowsPath? companion,
    ProbedMedia? audio,
    WindowsPath output,
    ProcessCancellation signal,
    void Function(MediaCounters) progress, {
    ConversionPreferences preferences = const ConversionPreferences(),
    EncoderCandidate videoEncoder = const EncoderCandidate(VideoEncoder.cpu),
  }) async {
    final primaryAudio = companion == null ? primary.audio : audio?.audio;
    final onlyAudio = plan.profile.format == 'mp3';
    final rate = plan.profile.bitrate;
    final canRemux = canCopyVideo(primary, preferences);
    final accelerated = !onlyAudio && !canRemux && videoEncoder.hardware;
    if (onlyAudio) {
      if (!supportedMp3Bitrates.contains(rate)) {
        throw const ExecutionFailure(ExecutionIssue.unsupportedBitrate);
      }
      final report = await _runner.run(
        ProcessRequest(
          executable: ffmpeg,
          workingDirectory: _parent(output),
          arguments: const ['-hide_banner', '-encoders'],
          timeout: const Duration(seconds: 15),
        ),
        cancellation: signal,
      );
      _requireSuccess(report, ExecutionIssue.conversion);
      if (!RegExp(
        r'^\s*A\S*\s+libmp3lame\s',
        multiLine: true,
      ).hasMatch(report.stdout)) {
        throw const ExecutionFailure(
          ExecutionIssue.conversion,
          'libmp3lame indisponível.',
        );
      }
    }
    await _ffmpeg(
      ffmpeg,
      output,
      [
        if (accelerated) ...videoEncoder.inputOptions,
        ..._input(input),
        if (companion != null) ..._input(companion),
        if (onlyAudio) ...[
          '-map',
          '0:${primaryAudio!.index}',
          '-vn',
          '-c:a',
          'libmp3lame',
          '-b:a',
          '${rate}k',
          if (rate! < 32 || rate == 144) ...[
            '-ar',
            '22050',
          ] else ...[
            '-ar',
            '44100',
          ],
          '-f',
          'mp3',
        ] else ...[
          '-map',
          '0:${primary.video!.index}',
          if (primaryAudio != null) ...[
            '-map',
            '${companion == null ? 0 : 1}:${primaryAudio.index}',
          ],
          if (canRemux) ...[
            '-c:v',
            'copy',
          ] else
            ...videoEncoder.options(preferences.profile),
          if (primaryAudio != null) ...[
            '-c:a',
            primaryAudio.codec == 'aac' ? 'copy' : 'aac',
          ],
          '-movflags',
          '+faststart',
          '-f',
          'mp4',
        ],
      ],
      signal,
      primary.durationMs,
      progress,
      hardware: accelerated ? videoEncoder : null,
    );
  }

  Future<void> decorate(
    WindowsPath ffmpeg,
    ExecutionPlan plan,
    WindowsPath input,
    WindowsPath? cover,
    MediaMetadata data,
    WindowsPath output,
    ProcessCancellation signal,
    int durationMs,
  ) => _ffmpeg(
    ffmpeg,
    output,
    [
      ..._input(input),
      if (cover != null) ..._input(cover),
      '-map',
      '0',
      if (cover != null) ...['-map', '1:v:0'],
      '-c',
      'copy',
      if (cover != null) ...[
        '-c:v:${plan.profile.format == 'mp4' ? 1 : 0}',
        'mjpeg',
        '-disposition:v:${plan.profile.format == 'mp4' ? 1 : 0}',
        'attached_pic',
      ],
      for (final tag in [
        ('title', data.title),
        ('artist', data.artist),
        ('album', data.album),
        ('date', data.year),
      ])
        if (tag.$2 != null) ...['-metadata', '${tag.$1}=${tag.$2}'],
      if (plan.profile.format == 'mp4') ...['-movflags', '+faststart'],
      '-f',
      plan.profile.format,
    ],
    signal,
    durationMs,
    (_) {},
  );

  Future<void> formatSubtitle(
    WindowsPath ffmpeg,
    WindowsPath input,
    SubtitleFormat format,
    WindowsPath output,
    ProcessCancellation signal,
  ) async {
    final report = await _runner.run(
      ProcessRequest(
        executable: ffmpeg,
        workingDirectory: _parent(output),
        arguments: [
          '-hide_banner',
          '-nostdin',
          '-n',
          ..._input(input),
          '-map',
          '0:s:0',
          '-c:s',
          format == SubtitleFormat.srt ? 'srt' : 'webvtt',
          '-f',
          format == SubtitleFormat.srt ? 'srt' : 'webvtt',
          output.value,
        ],
        timeout: const Duration(minutes: 1),
      ),
      cancellation: signal,
    );
    _requireSuccess(report, ExecutionIssue.validation);
  }

  Future<void> appendSubtitle(
    WindowsPath ffmpeg,
    WindowsPath media,
    WindowsPath subtitle,
    WindowsPath output,
    String language,
    int existingTracks,
    int durationMs,
    ProcessCancellation signal,
  ) => _ffmpeg(
    ffmpeg,
    output,
    [
      ..._input(media),
      ..._input(subtitle),
      '-map',
      '0:v?',
      '-map',
      '0:a?',
      '-map',
      '0:s?',
      '-map',
      '1:s:0',
      '-c',
      'copy',
      '-c:s:$existingTracks',
      'mov_text',
      '-metadata:s:s:$existingTracks',
      'language=${_mp4Language(language)}',
      '-metadata:s:s:$existingTracks',
      'handler_name=$language',
      '-disposition:s:$existingTracks',
      '0',
      '-movflags',
      '+faststart',
      '-f',
      'mp4',
    ],
    signal,
    durationMs,
    (_) {},
    preserveMetadata: true,
  );

  Future<void> _ffmpeg(
    WindowsPath exe,
    WindowsPath output,
    List<String> params,
    ProcessCancellation signal,
    int durationMs,
    void Function(MediaCounters) progress, {
    EncoderCandidate? hardware,
    bool preserveMetadata = false,
  }) async {
    final clock = Stopwatch()..start();
    final cancellation = ProcessCancellation();
    final unsubscribe = signal.listen(cancellation.cancel);
    var stalled = false;
    var seen = -1.0;
    var lastAdvance = Duration.zero;
    final watchdog = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!signal.isCancelled &&
          clock.elapsed - lastAdvance > const Duration(minutes: 5)) {
        stalled = true;
        cancellation.cancel();
      }
    });
    final lines = _Lines(
      FfmpegProgress(durationMs, () => clock.elapsed, (event) {
        if ((event.fraction ?? -1) > seen) {
          seen = event.fraction!;
          lastAdvance = clock.elapsed;
        }
        progress(event);
      }).line,
    );
    final ProcessReport report;
    try {
      report = await _runner.run(
        ProcessRequest(
          executable: exe,
          workingDirectory: _parent(output),
          arguments: [
            '-nostdin',
            '-n',
            '-v',
            'error',
            '-nostats',
            '-progress',
            'pipe:1',
            ...params,
            if (!preserveMetadata) ...[
              '-map_metadata',
              '-1',
              '-map_chapters',
              '-1',
            ],
            output.value,
          ],
          timeout: const Duration(hours: 24),
        ),
        cancellation: cancellation,
        onOutput: lines.consume,
      );
    } finally {
      watchdog.cancel();
      unsubscribe();
    }
    if (signal.isCancelled) {
      throw const ExecutionFailure(ExecutionIssue.cancelled);
    }
    if (stalled) {
      throw const ExecutionFailure(
        ExecutionIssue.timeout,
        'O FFmpeg parou de avançar.',
      );
    }
    final diagnostic = report.stderr.toLowerCase();
    if (hardware != null &&
        !signal.isCancelled &&
        report.outcome == ProcessOutcome.exited &&
        report.exitCode != 0 &&
        !report.truncated &&
        !RegExp(
          r'no space|disk full|permission denied|access is denied|sharing violation|i/o error|input/output error|invalid data found|corrupt|error submitting a packet',
        ).hasMatch(diagnostic) &&
        (hardwareDriverError(diagnostic) ||
            (diagnostic.contains(hardware.codec) &&
                RegExp(
                  r'error while opening encoder|could not open encoder|failed to (?:create|initializ|encode)|encodepicture|mfxvideoencode',
                ).hasMatch(diagnostic)))) {
      throw ExecutionFailure(
        ExecutionIssue.hardwareEncoding,
        hardwareDriverError(diagnostic)
            ? 'Falha no driver ou runtime.'
            : 'Falha ao inicializar ou executar o encoder.',
      );
    }
    _requireSuccess(
      report,
      preserveMetadata ? ExecutionIssue.nativeMerge : ExecutionIssue.conversion,
    );
  }

  static List<String> _input(WindowsPath path) => [
    '-protocol_whitelist',
    'file',
    '-i',
    path.value,
  ];
}

String _mp4Language(String code) =>
    switch (code.toLowerCase().split('-').first) {
      'pt' => 'por',
      'en' => 'eng',
      'es' => 'spa',
      'fr' => 'fra',
      'de' => 'deu',
      'it' => 'ita',
      'ja' => 'jpn',
      'zh' => 'zho',
      'ko' => 'kor',
      'ru' => 'rus',
      final code when code.length == 3 => code,
      _ => 'und',
    };

final class FfmpegProgress {
  FfmpegProgress(this.durationMs, this.elapsed, this.emit);
  final int durationMs;
  final Duration Function() elapsed;
  final void Function(MediaCounters) emit;
  int? _time;
  double? _fps;
  double? _speed;

  void line(String value) {
    final separator = value.indexOf('=');
    if (separator < 0) return;
    final data = value.substring(separator + 1).trim();
    switch (value.substring(0, separator)) {
      case 'out_time_us':
        _time = int.tryParse(data);
      case 'fps':
        _fps = _scalar(data);
      case 'speed':
        _speed = data.endsWith('x')
            ? _scalar(data.substring(0, data.length - 1))
            : null;
      case 'progress':
        final time = _time;
        final speed = _speed;
        final remaining = time == null ? null : durationMs * 1000 - time;
        emit((
          bytes: null,
          total: null,
          speed: null,
          eta: remaining == null || speed == null || speed <= 0
              ? null
              : (remaining.clamp(0, durationMs * 1000) / (speed * 1000000))
                    .ceil(),
          fraction: time == null || durationMs <= 0
              ? null
              : time / (durationMs * 1000),
          fps: _fps,
          realtime: speed,
          elapsedSeconds: elapsed().inSeconds,
        ));
        _time = null;
        _fps = null;
        _speed = null;
    }
  }
}

final class CoverSource {
  const CoverSource();

  Future<bool> fetch(
    Uri uri,
    WindowsPath output,
    ProcessCancellation signal,
  ) async {
    if (signal.isCancelled) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final unsubscribe = signal.listen(() => client.close(force: true));
    final deadline = Timer(
      const Duration(seconds: 15),
      () => client.close(force: true),
    );
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 8));
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode != 200 ||
          response.contentLength > 5 * 1024 * 1024) {
        return false;
      }
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 8))) {
        if (bytes.length + chunk.length > 5 * 1024 * 1024) return false;
        bytes.addAll(chunk);
      }
      if (bytes.length < 12 ||
          !(bytes[0] == 0xff && bytes[1] == 0xd8 ||
              bytes[0] == 0x89 &&
                  String.fromCharCodes(bytes.getRange(1, 4)) == 'PNG' ||
              String.fromCharCodes(bytes.getRange(0, 4)) == 'RIFF' &&
                  String.fromCharCodes(bytes.getRange(8, 12)) == 'WEBP')) {
        return false;
      }
      await File(output.value).create(exclusive: true);
      await File(output.value).writeAsBytes(bytes, flush: true);
      return true;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      deadline.cancel();
      unsubscribe();
      client.close(force: true);
    }
  }
}

final class _Lines {
  _Lines(this.handle);
  final void Function(String) handle;
  String pending = '';

  void consume(OutputChunk chunk) {
    if (chunk.channel != OutputChannel.stdout) return;
    final lines = (pending + chunk.text).split(RegExp(r'[\r\n]+'));
    pending = lines.removeLast();
    if (pending.length > 4096) pending = '';
    for (final line in lines) {
      if (line.length <= 4096) handle(line);
    }
  }
}

WindowsPath _parent(WindowsPath file) =>
    WindowsPath.parse(p.windows.dirname(file.value), localOnly: true);

void _requireSuccess(
  ProcessReport report,
  ExecutionIssue failed, {
  bool youtube = false,
}) {
  final outcome = switch (report.outcome) {
    ProcessOutcome.cancelled => ExecutionIssue.cancelled,
    ProcessOutcome.timedOut => ExecutionIssue.timeout,
    ProcessOutcome.startFailed => ExecutionIssue.start,
    ProcessOutcome.exited => null,
  };
  if (outcome != null) throw ExecutionFailure(outcome);
  final lower = report.stderr.toLowerCase();
  if (lower.contains('no space left') || lower.contains('disk full')) {
    throw const ExecutionFailure(ExecutionIssue.diskFull);
  }
  if (lower.contains('permission denied') ||
      lower.contains('access is denied')) {
    throw const ExecutionFailure(ExecutionIssue.permission);
  }
  if (youtube) {
    final problem = classifyDiagnostic(
      report.stderr,
      QueryKind.video,
      report.exitCode,
    );
    final issue = switch (problem) {
      QueryProblem.robot => ExecutionIssue.robot,
      QueryProblem.captcha => ExecutionIssue.captcha,
      QueryProblem.authentication => ExecutionIssue.authentication,
      QueryProblem.accessSourceChanged => ExecutionIssue.accessSourceChanged,
      QueryProblem.sessionExpired => ExecutionIssue.sessionExpired,
      QueryProblem.accessDenied => ExecutionIssue.accessDenied,
      QueryProblem.rateLimit => ExecutionIssue.rateLimit,
      QueryProblem.providerLimit => ExecutionIssue.providerLimit,
      QueryProblem.transient => ExecutionIssue.transient,
      QueryProblem.network => ExecutionIssue.network,
      QueryProblem.videoUnavailable => ExecutionIssue.unavailable,
      _ => null,
    };
    if (issue != null) {
      throw ExecutionFailure(
        issue,
        null,
        issue == ExecutionIssue.providerLimit
            ? retryAfter(report.stderr)
            : null,
      );
    }
  }
  if (report.exitCode != 0) throw ExecutionFailure(failed);
}

double? _scalar(Object? value) {
  final number = value is num
      ? value.toDouble()
      : value is String
      ? double.tryParse(value)
      : null;
  return number?.isFinite == true ? number : null;
}

String? _metadataText(Object? value) {
  if (value == null) return null;
  final result = value
      .toString()
      .replaceAll(RegExp(r'[\x00-\x1f]'), ' ')
      .trim();
  return result.isEmpty || result.length > 512 ? null : result;
}

Uri? _thumbnail(Object? raw) {
  final url = raw is String && raw.length <= 2048 ? Uri.tryParse(raw) : null;
  if (url == null ||
      url.scheme != 'https' ||
      url.authority.contains('@') ||
      url.hasPort) {
    return null;
  }
  return {
        'i.ytimg.com',
        'i1.ytimg.com',
        'i2.ytimg.com',
        'i3.ytimg.com',
        'i4.ytimg.com',
        'img.youtube.com',
      }.contains(url.host)
      ? url
      : null;
}

ArtifactStamp requireArtifactStamp(ArtifactStamp? stamp) {
  if (stamp == null ||
      stamp.bytes <= 0 ||
      !stamp.physicalKey.startsWith('file-id:')) {
    throw const ExecutionFailure(ExecutionIssue.validation);
  }
  return stamp;
}
