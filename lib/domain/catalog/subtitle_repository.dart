import '../../core/windows_path.dart';
import '../execution/execution.dart';
import 'artifact_validation.dart';
import 'planning.dart';
import 'subtitle_selection.dart';

typedef SubtitleTarget = ({
  String videoId,
  String title,
  WindowsPath directory,
  String directoryKey,
  WindowsPath file,
  SubtitleTrack track,
  SubtitleFormat format,
  SubtitleMode mode,
  int? jobId,
  int? artifactId,
});

typedef SubtitleEntry = ({
  int id,
  String videoId,
  String? title,
  String? language,
  String? source,
  String format,
  String mode,
  String state,
  String? path,
  String destination,
  int? mediaArtifactId,
  int updatedAt,
});

abstract interface class SubtitleRepository {
  Future<int> reserve(SubtitleTarget target);
  Future<void> stage(int attempt, String directory, String identity);
  Future<void> prepare(
    int attempt,
    PublicationIntent intent, {
    ArtifactStamp? previous,
  });
  Future<void> complete(
    int attempt,
    SubtitleTarget target,
    PublicationIntent intent,
  );
  Future<void> fail(int attempt, ExecutionIssue issue);
  Future<void> note({
    required String videoId,
    required int? jobId,
    required int? artifactId,
    required WindowsPath destination,
    required OutputOptions options,
    ExecutionIssue? issue,
  });
  Future<List<SubtitleEntry>> entries({int? artifactId});
  Future<({WindowsPath file, ArtifactStamp stamp})?> verifiedFile(int id);
}

typedef SubtitleRecovery = ({
  int id,
  SubtitleTarget target,
  String staging,
  String stagingIdentity,
  PublicationIntent intent,
  ArtifactStamp? previous,
});

abstract interface class SubtitleRecoveryRepository {
  Future<void> markInterrupted();
  Future<List<SubtitleRecovery>> pendingPublications();
  Future<void> discardIntent(int attempt);
}

abstract interface class ExistingMediaSubtitles {
  Future<void> assertReplacement(SubtitleTarget target, ArtifactStamp expected);
  Future<void> completeReplacement(
    int attempt,
    SubtitleTarget target,
    PublicationIntent intent,
    ArtifactStamp previous,
  );
}
