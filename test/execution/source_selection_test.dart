import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/execution/source_selection.dart';

Map<String, Object> format(String id, int height, String video, String audio) =>
    {'format_id': id, 'height': height, 'vcodec': video, 'acodec': audio};

void main() {
  final formats = parseSourceFormats([
    format('4k', 2160, 'av01', 'none'),
    format('hd-avc', 1080, 'avc1', 'none'),
    format('hd-vp9', 1080, 'vp9', 'opus'),
    format('720-avc', 720, 'avc1', 'mp4a.40.2'),
    format('360-avc', 360, 'avc1', 'mp4a.40.2'),
    format('aac', 0, 'none', 'mp4a.40.2'),
    format('bad+value', 480, 'avc1', 'mp4a.40.2'),
  ]);

  test(
    'prioriza resolução sem upscale e codecs compatíveis na mesma altura',
    () {
      for (final (quality, height) in [
        (VideoQuality.original, 2160),
        (VideoQuality.high, 1080),
        (VideoQuality.medium, 720),
        (VideoQuality.low, 360),
      ]) {
        final result = chooseSource(OutputProfile.video(quality), formats);
        expect(result.primary.height, height);
        if (quality == VideoQuality.low) {
          expect(result.warning, contains('480p'));
        }
        if (quality == VideoQuality.high) {
          expect(result.primary.id, 'hd-avc');
          expect(result.audio?.id, 'aac');
        }
        if (quality == VideoQuality.medium) expect(result.audio, isNull);
      }
    },
  );

  test(
    'MP3 seleciona faixa sem vídeo, recusa taxa incompatível e mídia sem faixa',
    () {
      for (final kbps in [320, 192, 128, 144, 224]) {
        final result = chooseSource(OutputProfile.audio(kbps), formats);
        expect(result.primary.video, isFalse);
        expect(result.warning, contains('não melhora'));
      }
      expect(
        () => chooseSource(OutputProfile.audio(225), formats),
        throwsA(
          isA<ExecutionFailure>().having(
            (e) => e.issue,
            'issue',
            ExecutionIssue.unsupportedBitrate,
          ),
        ),
      );
      expect(
        () => chooseSource(
          OutputProfile.audio(192),
          formats.where((f) => f.video).toList(),
        ),
        throwsA(
          isA<ExecutionFailure>().having(
            (e) => e.issue,
            'issue',
            ExecutionIssue.noFormat,
          ),
        ),
      );
    },
  );

  test('vídeo mudo legítimo e ausência de resolução compatível', () {
    final mudo = formats.where((item) => item.id == '4k').toList();
    expect(
      chooseSource(
        const OutputProfile.video(VideoQuality.original),
        mudo,
      ).hasAudio,
      isFalse,
    );
    expect(
      () => chooseSource(const OutputProfile.video(VideoQuality.low), mudo),
      throwsA(
        isA<ExecutionFailure>().having(
          (e) => e.issue,
          'issue',
          ExecutionIssue.noFormat,
        ),
      ),
    );
  });
}
