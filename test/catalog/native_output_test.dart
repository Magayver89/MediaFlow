import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/catalog/native_output.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';

Map<String, Object> format(
  String id,
  String extension, {
  String video = 'none',
  String audio = 'none',
  int height = 720,
  bool drm = false,
  String protocol = 'https',
}) => {
  'format_id': id,
  'ext': extension,
  'vcodec': video,
  'acodec': audio,
  'height': height,
  'fps': 30,
  'protocol': protocol,
  'has_drm': drm,
};

void main() {
  test('a resolução prevalece sobre o arquivo único e o codec H.264', () {
    final catalog = NativeCatalog.fromYoutube([
      format('one', 'mp4', video: 'avc1.64001f', audio: 'mp4a.40.2'),
      format('vp9', 'webm', video: 'vp09.00.50.08', height: 1080),
      format('opus', 'webm', audio: 'opus'),
    ]);
    final high = chooseNative(VideoQuality.high, catalog)!;
    expect(high.streamCopy, isTrue);
    expect(high.primary.videoCodec, 'vp9');
    expect(high.primary.height, 1080);
    expect(high.extension, 'webm');
    expect(NativePlan.read(high.toJson())!.matches(high), isTrue);
    final medium = chooseNative(VideoQuality.medium, catalog)!;
    expect(medium.streamCopy, isFalse);
    expect(medium.extension, 'mp4');
    expect(medium.primary.height, 720);
  });

  test('áudio bloqueado não converte uma origem com áudio em vídeo mudo', () {
    final catalog = NativeCatalog.fromYoutube([
      format('video', 'webm', video: 'av01.0.08M.08'),
      format('drm', 'm4a', audio: 'aac', drm: true),
      format('hls', 'webm', audio: 'opus', protocol: 'm3u8'),
      format('unknown', 'flv', audio: 'aac'),
    ]);
    expect(catalog!.hasAudio, isTrue);
    expect(chooseNative(VideoQuality.original, catalog), isNull);
  });
}
