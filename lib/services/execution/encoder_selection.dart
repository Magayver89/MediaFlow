import '../../domain/execution/conversion_preferences.dart';

typedef GraphicsAdapter = ({
  String vendor,
  String model,
  String? driver,
  String? kind,
  String? pciModel,
  String? hardwareId,
});

enum EncoderStatus {
  available('Disponível'),
  unsupported('Não suportado'),
  excluded('Encoder ausente no FFmpeg'),
  driver('Driver incompatível'),
  failed('Falha no teste');

  const EncoderStatus(this.label);
  final String label;
}

final class EncoderCandidate {
  const EncoderCandidate(this.encoder, {this.device, this.label, this.index});
  final VideoEncoder encoder;
  final String? device;
  final String? label;
  final int? index;

  String get codec => encoder.codec!;
  bool get hardware => encoder.vendor != null;

  List<String> get inputOptions => switch (encoder) {
    VideoEncoder.qsv when index != null => [
      '-init_hw_device',
      'qsv=mf:hw,child_device=$index,child_device_type=d3d11va',
    ],
    VideoEncoder.amf when index != null => [
      '-init_hw_device',
      'd3d11va=mf:$index',
      '-filter_hw_device',
      'mf',
    ],
    _ => const [],
  };

  List<String> options(PerformanceProfile profile) {
    final quality = profile.index;
    final qp = [27, 23, 19][quality];
    return [
      '-c:v',
      codec,
      ...switch (encoder) {
        VideoEncoder.cpu => [
          '-preset',
          ['veryfast', 'fast', 'medium'][quality],
          '-crf',
          ['21', '20', '18'][quality],
          '-pix_fmt',
          'yuv420p',
        ],
        VideoEncoder.nvenc => [
          if (index != null) ...['-gpu', '$index'],
          '-preset',
          ['p2', 'p4', 'p6'][quality],
          '-rc',
          'vbr',
          '-cq',
          '$qp',
          '-b:v',
          '0',
          '-pix_fmt',
          'nv12',
        ],
        VideoEncoder.qsv => [
          '-preset',
          ['veryfast', 'medium', 'slow'][quality],
          '-global_quality',
          '$qp',
          '-pix_fmt',
          'nv12',
        ],
        VideoEncoder.amf => [
          '-quality',
          ['speed', 'balanced', 'quality'][quality],
          '-rc',
          'cqp',
          '-qp_i',
          '$qp',
          '-qp_p',
          '$qp',
          '-qp_b',
          '${qp + 2}',
          if (index == null) ...[
            '-pix_fmt',
            'nv12',
          ] else ...[
            '-vf',
            'format=nv12,hwupload',
          ],
        ],
        VideoEncoder.automatic => throw StateError('Encoder não resolvido.'),
      },
    ];
  }
}

typedef EncoderProbe = ({
  EncoderCandidate candidate,
  EncoderStatus status,
  String? detail,
  int? elapsedMs,
});

typedef EncoderReport = ({
  List<GraphicsAdapter> adapters,
  List<EncoderProbe> encoders,
  bool inventoryAvailable,
});

List<EncoderCandidate> conversionOrder(
  ConversionPreferences preferences,
  List<EncoderProbe> probes,
) {
  const cpu = EncoderCandidate(VideoEncoder.cpu);
  if (preferences.encoder == VideoEncoder.cpu) return [cpu];
  final available =
      probes
          .where(
            (probe) =>
                probe.status == EncoderStatus.available &&
                probe.candidate.hardware,
          )
          .toList()
        ..sort((a, b) => a.elapsedMs!.compareTo(b.elapsedMs!));
  final choices = preferences.encoder == VideoEncoder.automatic
      ? available
      : available.where(
          (probe) =>
              probe.candidate.encoder == preferences.encoder &&
              (preferences.device == null ||
                  probe.candidate.device == preferences.device),
        );
  return [
    ...choices.map((probe) => probe.candidate),
    if (preferences.cpuFallback) cpu,
  ];
}

bool hardwareDriverError(String text) => RegExp(
  r'nvencodeapi|nvcuda|amfrt|minimum required .*driver|driver.{0,40}(?:unsupported|incompatible|too old|does not support)|unsupported (?:driver|api version)|mfx_err_unsupported',
  caseSensitive: false,
).hasMatch(text);
