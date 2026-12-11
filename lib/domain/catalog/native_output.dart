import '../persistence/job_repository.dart';

const nativeExtensions = {'mp4', 'webm', 'mkv'};
const libraryMediaExtensions = {'mp3', ...nativeExtensions};
const _videoCodecs = {'h264', 'vp9', 'av1', 'hevc', 'vp8'};
const _audioCodecs = {'aac', 'opus', 'vorbis', 'mp3'};
final _formatId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,47}$');

String? _codec(Object? value) => switch (value) {
  String text when text.startsWith('avc1') || text.startsWith('avc3') => 'h264',
  String text when text.startsWith('vp09') => 'vp9',
  String text when text.startsWith('av01') => 'av1',
  String text when text.startsWith('hev1') || text.startsWith('hvc1') => 'hevc',
  String text when text.startsWith('mp4a.40.') => 'aac',
  String text when {..._videoCodecs, ..._audioCodecs}.contains(text) => text,
  _ => null,
};

bool _present(Object? value) =>
    value is String && value.isNotEmpty && value != 'none';
int? _integer(Object? value) => value is int && value > 0 ? value : null;
double? _rate(Object? value) =>
    value is num && value.isFinite && value > 0 ? value.toDouble() : null;

typedef NativeTrack = ({
  String id,
  String extension,
  String container,
  String? videoCodec,
  String? audioCodec,
  int? height,
  double? fps,
  double? videoRate,
  double? audioRate,
  int? bytes,
});

Map<String, Object?> nativeTrackJson(NativeTrack track) => {
  'id': track.id,
  'extension': track.extension,
  'container': track.container,
  'videoCodec': track.videoCodec,
  'audioCodec': track.audioCodec,
  'height': track.height,
  'fps': track.fps,
  'videoRate': track.videoRate,
  'audioRate': track.audioRate,
  'bytes': track.bytes,
};

NativeTrack? _readTrack(Object? value) {
  if (value is! Map) return null;
  final id = value['id'];
  final extension = value['extension'];
  final container = value['container'];
  final video = value['videoCodec'];
  final audio = value['audioCodec'];
  final height = _integer(value['height']);
  if (id is! String ||
      !_formatId.hasMatch(id) ||
      extension is! String ||
      !{...nativeExtensions, 'm4a'}.contains(extension) ||
      container != (extension == 'm4a' ? 'mp4' : extension) ||
      (video != null &&
          (!_videoCodecs.contains(video) ||
              height == null ||
              extension == 'm4a')) ||
      (audio != null && !_audioCodecs.contains(audio)) ||
      (audio == null && video == null)) {
    return null;
  }
  return (
    id: id,
    extension: extension,
    container: container as String,
    videoCodec: video as String?,
    audioCodec: audio as String?,
    height: height,
    fps: _rate(value['fps']),
    videoRate: _rate(value['videoRate']),
    audioRate: _rate(value['audioRate']),
    bytes: _integer(value['bytes']),
  );
}

final class NativeCatalog {
  NativeCatalog(Iterable<NativeTrack> tracks, {required this.hasAudio})
    : tracks = List.unmodifiable(tracks);

  final List<NativeTrack> tracks;
  final bool hasAudio;

  static NativeCatalog? fromYoutube(Object? value) {
    if (value is! List) return null;
    final tracks = <NativeTrack>[];
    var hasAudio = false;
    for (final row in value.whereType<Map>()) {
      final containsAudio = _present(row['acodec']);
      hasAudio = hasAudio || containsAudio;
      if (row['protocol'] != 'https' ||
          (row['has_drm'] != null && row['has_drm'] != false)) {
        continue;
      }
      final video = _codec(row['vcodec']);
      final audio = _codec(row['acodec']);
      if ((_present(row['vcodec']) && video == null) ||
          (containsAudio && audio == null)) {
        continue;
      }
      final ext = row['ext'];
      final track = _readTrack({
        'id': row['format_id'],
        'extension': ext,
        'container': ext == 'm4a' ? 'mp4' : ext,
        'videoCodec': video,
        'audioCodec': audio,
        'height': row['height'],
        'fps': row['fps'],
        'videoRate': row['vbr'] ?? row['tbr'],
        'audioRate': row['abr'],
        'bytes': row['filesize'] ?? row['filesize_approx'],
      });
      if (track != null) tracks.add(track);
    }
    return NativeCatalog(tracks, hasAudio: hasAudio);
  }

  Map<String, Object?> toJson() => {
    'hasAudio': hasAudio,
    'tracks': tracks.map(nativeTrackJson).toList(),
  };

  static NativeCatalog? read(Object? value) {
    if (value is! Map ||
        value['tracks'] is! List ||
        value['hasAudio'] is! bool) {
      return null;
    }
    return NativeCatalog(
      (value['tracks'] as List).map(_readTrack).nonNulls,
      hasAudio: value['hasAudio'] as bool,
    );
  }
}

final class NativePlan {
  const NativePlan._(this.extension, this.primary, this.companion);
  final String extension;
  final NativeTrack primary;
  final NativeTrack? companion;
  bool get streamCopy => companion != null;
  String? get audioCodec => (companion ?? primary).audioCodec;

  Map<String, Object?> toJson() => {
    'extension': extension,
    'container': extension,
    'primary': nativeTrackJson(primary),
    'companion': companion == null ? null : nativeTrackJson(companion!),
    'streamCopy': streamCopy,
  };

  static NativePlan? read(Object? value) {
    if (value is! Map) return null;
    final track = _readTrack(value['primary']);
    final companion = _readTrack(value['companion']);
    if (track == null ||
        track.videoCodec == null ||
        (value['companion'] != null && companion == null) ||
        (companion != null &&
            (companion.videoCodec != null ||
                track.audioCodec != null ||
                companion.id == track.id))) {
      return null;
    }
    final ext = companion == null
        ? track.extension
        : _container(track, companion);
    if (!nativeExtensions.contains(ext) ||
        value['extension'] != ext ||
        value['container'] != ext ||
        value['streamCopy'] != (companion != null)) {
      return null;
    }
    return NativePlan._(ext, track, companion);
  }

  bool matches(NativePlan current) =>
      extension == current.extension &&
      _identity(primary) == _identity(current.primary) &&
      _identity(companion) == _identity(current.companion);
}

Object? _identity(NativeTrack? track) => track == null
    ? null
    : (
        track.id,
        track.extension,
        track.container,
        track.videoCodec,
        track.audioCodec,
        track.height,
        track.fps,
      );

String _container(NativeTrack video, NativeTrack audio) {
  if ({'h264', 'hevc', 'av1'}.contains(video.videoCodec) &&
      audio.audioCodec == 'aac') {
    return 'mp4';
  }
  if ({'vp8', 'vp9', 'av1'}.contains(video.videoCodec) &&
      {'opus', 'vorbis'}.contains(audio.audioCodec)) {
    return 'webm';
  }
  return 'mkv';
}

NativePlan? chooseNative(VideoQuality quality, NativeCatalog? catalog) {
  if (catalog == null) return null;
  final cap = switch (quality) {
    VideoQuality.original => null,
    VideoQuality.high => 1080,
    VideoQuality.medium => 720,
    VideoQuality.low => 480,
  };
  final videos =
      catalog.tracks
          .where(
            (track) =>
                track.videoCodec != null &&
                (cap == null || track.height! <= cap),
          )
          .toList()
        ..sort((a, b) {
          final height = b.height!.compareTo(a.height!);
          if (height != 0) return height;
          final fps = (b.fps ?? 0).compareTo(a.fps ?? 0);
          if (fps != 0) return fps;
          final rate = (b.videoRate ?? 0).compareTo(a.videoRate ?? 0);
          if (rate != 0) return rate;
          if ((a.audioCodec == null) != (b.audioCodec == null)) {
            return a.audioCodec == null ? 1 : -1;
          }
          return a.id.compareTo(b.id);
        });
  if (videos.isEmpty) return null;
  final audio =
      catalog.tracks
          .where(
            (track) => track.videoCodec == null && track.audioCodec != null,
          )
          .toList()
        ..sort((a, b) {
          final rate = (b.audioRate ?? 0).compareTo(a.audioRate ?? 0);
          return rate != 0 ? rate : a.id.compareTo(b.id);
        });
  for (final video in videos.takeWhile(
    (track) => track.height == videos.first.height,
  )) {
    if (video.audioCodec != null || !catalog.hasAudio) {
      return NativePlan._(video.extension, video, null);
    }
    final companion = audio.where((track) => track.id != video.id).firstOrNull;
    if (companion != null) {
      return NativePlan._(_container(video, companion), video, companion);
    }
  }
  return null;
}
