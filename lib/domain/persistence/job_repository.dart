import 'dart:convert';

import '../../core/windows_path.dart';

enum VideoQuality { original, high, medium, low }

enum JobStatus {
  queued,
  querying,
  downloading,
  merging,
  converting,
  validating,
  paused,
  interrupted,
  succeeded,
  failed,
  cancelled,
  unavailable,
}

enum AttemptFailure { failed, cancelled, unavailable }

final class OutputProfile {
  const OutputProfile.video(VideoQuality this.quality)
    : format = 'mp4',
      bitrate = null;

  const OutputProfile.original(VideoQuality this.quality)
    : format = 'original',
      bitrate = null;

  factory OutputProfile.audio(int bitrate) {
    if (bitrate < 8 || bitrate > 320) {
      throw ArgumentError('Taxa MP3 fora da faixa de 8 a 320 kbps.');
    }
    return OutputProfile._audio(bitrate);
  }

  const OutputProfile._audio(this.bitrate) : format = 'mp3', quality = null;

  final String format;
  final VideoQuality? quality;
  final int? bitrate;
  String get identity => jsonEncode([format, quality?.name ?? bitrate]);
}

typedef DownloadJob = ({
  int id,
  String videoId,
  String? playlistId,
  int? position,
  String profile,
  WindowsPath destination,
  JobStatus status,
});
typedef JobAttempt = ({
  int id,
  int number,
  JobStatus status,
  DateTime startedAt,
  DateTime? endedAt,
});
typedef ArtifactRecord = ({
  WindowsPath path,
  int bytes,
  int? height,
  int? bitrate,
});
typedef SubtitleRecord = ({
  String language,
  String source,
  String format,
  String mode,
  WindowsPath path,
});

final class DuplicateActiveJob implements Exception {
  const DuplicateActiveJob();
}

abstract interface class JobRepository {
  int enqueue({
    required String videoId,
    required OutputProfile profile,
    required WindowsPath destination,
    String? playlistId,
    int? position,
  });
  DownloadJob? find(int jobId);
  List<JobAttempt> attempts(int jobId);
  int startAttempt(int jobId);
  void failAttempt(int jobId, int attemptId, AttemptFailure failure);
  void recordSuccess(
    int jobId,
    int attemptId,
    ArtifactRecord artifact, {
    List<SubtitleRecord> subtitles = const [],
  });
  ArtifactRecord? findArtifact(int jobId);
  List<SubtitleRecord> listSubtitles(int jobId);

  /// Chamar sob propriedade exclusiva da fila, antes de iniciar trabalhadores.
  int recoverInterrupted();
}
