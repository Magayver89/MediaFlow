import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/services/execution/encoder_selection.dart';
import 'package:mediaflow/services/execution/external_media.dart';

void main() {
  const intel = EncoderCandidate(VideoEncoder.qsv, index: 0, device: 'intel');
  const nvidia = EncoderCandidate(
    VideoEncoder.nvenc,
    index: 1,
    device: 'nvidia',
  );
  const amd = EncoderCandidate(VideoEncoder.amf, index: 2, device: 'amd');
  EncoderProbe ready(EncoderCandidate candidate, int ms) => (
    candidate: candidate,
    status: EncoderStatus.available,
    detail: null,
    elapsedMs: ms,
  );

  test(
    'ordena dispositivos validados pelo tempo e respeita seleção manual',
    () {
      final probes = [ready(nvidia, 440), ready(intel, 210), ready(amd, 350)];
      expect(
        conversionOrder(
          const ConversionPreferences(),
          probes,
        ).map((e) => e.encoder),
        [
          VideoEncoder.qsv,
          VideoEncoder.amf,
          VideoEncoder.nvenc,
          VideoEncoder.cpu,
        ],
      );
      expect(
        conversionOrder(
          const ConversionPreferences(
            encoder: VideoEncoder.nvenc,
            device: 'nvidia',
            cpuFallback: false,
          ),
          probes,
        ),
        [nvidia],
      );
      expect(
        conversionOrder(
          const ConversionPreferences(
            encoder: VideoEncoder.nvenc,
            device: 'removed',
            cpuFallback: false,
          ),
          probes,
        ),
        isEmpty,
      );
      expect(
        conversionOrder(const ConversionPreferences(), [
          ready(intel, 210),
        ]).first,
        intel,
      );
      expect(
        conversionOrder(const ConversionPreferences(), [
          ready(nvidia, 210),
        ]).first,
        nvidia,
      );
      expect(
        conversionOrder(const ConversionPreferences(), []).single.encoder,
        VideoEncoder.cpu,
      );
    },
  );

  test(
    'encoder listado com driver incompatível não entra entre candidatos',
    () {
      final probes = <EncoderProbe>[
        (
          candidate: nvidia,
          status: EncoderStatus.driver,
          detail: 'fixture',
          elapsedMs: null,
        ),
        (
          candidate: amd,
          status: EncoderStatus.excluded,
          detail: null,
          elapsedMs: null,
        ),
      ];
      expect(
        conversionOrder(const ConversionPreferences(), probes).single.encoder,
        VideoEncoder.cpu,
      );
      expect(hardwareDriverError('Cannot load nvEncodeAPI64.dll'), isTrue);
      expect(hardwareDriverError('permission denied'), isFalse);
    },
  );

  test(
    'progresso FFmpeg calcula FPS, velocidade, duração e estimativa reais',
    () {
      final events = <MediaCounters>[];
      final input = FfmpegProgress(
        10000,
        () => const Duration(seconds: 3),
        events.add,
      );
      for (final line in [
        'fps=90.25',
        'speed=2.50x',
        'out_time_us=5000000',
        'progress=continue',
        'speed=N/A',
        'out_time_us=N/A',
        'progress=continue',
      ]) {
        input.line(line);
      }
      expect(events.first.fps, 90.25);
      expect(events.first.realtime, 2.50);
      expect(events.first.fraction, .5);
      expect(events.first.eta, 2);
      expect(events.first.elapsedSeconds, 3);
      expect(events.last.fps, isNull);
      expect(events.last.eta, isNull);
    },
  );
}
