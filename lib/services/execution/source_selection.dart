import '../../domain/execution/execution.dart';
import '../../domain/persistence/job_repository.dart';

typedef SourceFormat = ({
  String id,
  int? height,
  int? bytes,
  bool video,
  bool audio,
  String? videoCodec,
  String? audioCodec,
  double? audioRate,
  double? videoRate,
});
typedef SourceSelection = ({
  SourceFormat primary,
  SourceFormat? audio,
  bool hasAudio,
  String? warning,
});

bool isAvc(String? codec) =>
    codec == 'h264' || (codec?.startsWith('avc1') ?? false);
bool isAac(String? codec) =>
    codec == 'aac' || (codec?.startsWith('mp4a.40.') ?? false);

List<SourceFormat> parseSourceFormats(Object? value) {
  if (value is! List) return [];
  bool hasCodec(Object? value) =>
      value is String && value.isNotEmpty && value != 'none';
  return [
    for (final item in value.whereType<Map>())
      if (item['format_id'] case final String id
          when RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,47}$').hasMatch(id) &&
              (hasCodec(item['vcodec']) || hasCodec(item['acodec'])) &&
              item['has_drm'] != true)
        (
          id: id,
          height: item['height'] is int ? item['height'] as int : null,
          bytes: switch (item['filesize'] ?? item['filesize_approx']) {
            int value when value > 0 => value,
            _ => null,
          },
          video: hasCodec(item['vcodec']),
          audio: hasCodec(item['acodec']),
          videoCodec: item['vcodec'] is String
              ? item['vcodec'] as String
              : null,
          audioCodec: item['acodec'] is String
              ? item['acodec'] as String
              : null,
          audioRate: _positive(item['abr']),
          videoRate: _positive(item['vbr'] ?? item['tbr']),
        ),
  ];
}

SourceSelection chooseSource(
  OutputProfile profile,
  List<SourceFormat> formats,
) {
  final audio = formats.where((f) => f.audio && !f.video).toList();
  audio.sort((a, b) => _desc(a.audioRate ?? 0, b.audioRate ?? 0));
  if (profile.format == 'mp3') {
    if (!supportedMp3Bitrates.contains(profile.bitrate)) {
      throw const ExecutionFailure(ExecutionIssue.unsupportedBitrate);
    }
    if (audio.isEmpty) throw const ExecutionFailure(ExecutionIssue.noFormat);
    final source = audio.first;
    return (
      primary: source,
      audio: null,
      hasAudio: true,
      warning: 'O bitrate de saída não melhora a qualidade da faixa de origem.',
    );
  }

  final limit = switch (profile.quality!) {
    VideoQuality.original => null,
    VideoQuality.high => 1080,
    VideoQuality.medium => 720,
    VideoQuality.low => 480,
  };
  final videos = formats
      .where(
        (f) =>
            f.video &&
            f.height != null &&
            f.height! > 0 &&
            (limit == null || f.height! <= limit),
      )
      .toList();
  if (videos.isEmpty) throw const ExecutionFailure(ExecutionIssue.noFormat);
  final anyAudio = formats.any((f) => f.audio);
  final companion =
      audio.where((f) => isAac(f.audioCodec)).firstOrNull ??
      audio.firstOrNull ??
      formats.where((f) => f.audio).firstOrNull;
  int fit(SourceFormat f) =>
      (isAvc(f.videoCodec) ? 4 : 0) +
      (isAac(f.audio ? f.audioCodec : companion?.audioCodec) ? 2 : 0) +
      (f.audio ? 1 : 0);
  videos.sort((a, b) {
    final height = b.height!.compareTo(a.height!);
    if (height != 0) return height;
    final compatibility = fit(b).compareTo(fit(a));
    if (compatibility != 0) return compatibility;
    return _desc(a.videoRate ?? 0, b.videoRate ?? 0);
  });
  final selected = videos.first;
  return (
    primary: selected,
    audio: selected.audio ? null : companion,
    hasAudio: anyAudio,
    warning: limit != null && selected.height! < limit
        ? 'Resolução de origem: ${selected.height}p. O limite de ${limit}p não estava disponível.'
        : null,
  );
}

int _desc(double a, double b) => b.compareTo(a);
double? _positive(Object? value) =>
    value is num && value.isFinite && value > 0 ? value.toDouble() : null;
