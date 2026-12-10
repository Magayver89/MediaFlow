import 'dart:convert';

enum VideoEncoder {
  automatic('Automático'),
  nvenc('NVIDIA NVENC', 'h264_nvenc', '10de'),
  qsv('Intel Quick Sync', 'h264_qsv', '8086'),
  amf('AMD AMF', 'h264_amf', '1002'),
  cpu('CPU', 'libx264');

  const VideoEncoder(this.label, [this.codec, this.vendor]);
  final String label;
  final String? codec;
  final String? vendor;
}

enum PerformanceProfile {
  fast('Rápido'),
  balanced('Equilibrado'),
  quality('Qualidade máxima');

  const PerformanceProfile(this.label);
  final String label;
}

final class ConversionPreferences {
  const ConversionPreferences({
    this.encoder = VideoEncoder.automatic,
    this.profile = PerformanceProfile.balanced,
    this.preferRemux = true,
    this.cpuFallback = true,
    this.device,
  });

  final VideoEncoder encoder;
  final PerformanceProfile profile;
  final bool preferRemux;
  final bool cpuFallback;
  final String? device;

  String encode() => jsonEncode({
    'encoder': encoder.name,
    'profile': profile.name,
    'remux': preferRemux,
    'fallback': cpuFallback,
    'device': device,
  });

  static ConversionPreferences decode(Object? raw) {
    if (raw is! String) return const ConversionPreferences();
    try {
      final value = jsonDecode(raw);
      if (value is! Map) return const ConversionPreferences();
      final encoder = VideoEncoder.values
          .where((e) => e.name == value['encoder'])
          .firstOrNull;
      final profile = PerformanceProfile.values
          .where((e) => e.name == value['profile'])
          .firstOrNull;
      final device = value['device'];
      return ConversionPreferences(
        encoder: encoder ?? VideoEncoder.automatic,
        profile: profile ?? PerformanceProfile.balanced,
        preferRemux: value['remux'] != false,
        cpuFallback: value['fallback'] != false,
        device: device is String && device.length <= 150 ? device : null,
      );
    } on FormatException {
      return const ConversionPreferences();
    }
  }
}

typedef ConversionProgress = ({
  String encoder,
  String? gpu,
  PerformanceProfile? profile,
  double? fps,
  double? speed,
  int elapsedSeconds,
  int? etaSeconds,
});
