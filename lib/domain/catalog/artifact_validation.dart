enum AudioExpectation { optional, required, absent }

/// Critérios de saída conhecidos pelo produtor do artefato.
final class MediaExpectation {
  const MediaExpectation({
    required this.format,
    this.bytes,
    this.height,
    this.bitrateKbps,
    this.durationMs,
    this.videoCodec,
    this.audioCodec,
    this.audio = AudioExpectation.optional,
  });

  final String format;
  final int? bytes;
  final int? height;
  final int? bitrateKbps;
  final int? durationMs;
  final String? videoCodec;
  final String? audioCodec;
  final AudioExpectation audio;
}

typedef ArtifactStamp = ({
  String physicalKey,
  String sha256,
  int bytes,
  int modifiedMicros,
});

Map<String, Object> artifactStampJson(ArtifactStamp stamp) => {
  'physicalKey': stamp.physicalKey,
  'sha256': stamp.sha256,
  'bytes': stamp.bytes,
  'modifiedMicros': stamp.modifiedMicros,
};
