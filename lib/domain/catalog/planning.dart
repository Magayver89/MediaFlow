import 'dart:convert';

import '../../core/windows_path.dart';
import '../persistence/job_repository.dart';
import 'artifact_validation.dart';
import 'metadata.dart';

enum SubtitleMode { separate, embedded, both }

enum SubtitleFormat { srt, vtt }

enum ConflictChoice { none, replace, ignore, rename }

final class OutputOptions {
  OutputOptions({
    this.profile = const OutputProfile.video(VideoQuality.original),
    this.subtitles = false,
    this.allowAutomatic = false,
    this.language,
    this.subtitleFormat = SubtitleFormat.srt,
    this.subtitleMode = SubtitleMode.separate,
  }) {
    if (profile.format != 'mp4' && subtitleMode != SubtitleMode.separate) {
      throw ArgumentError('Este formato aceita somente legendas separadas.');
    }
    if (language != null &&
        !RegExp(r'^[A-Za-z0-9-]{1,48}$').hasMatch(language!)) {
      throw ArgumentError('Idioma de legenda inválido.');
    }
  }

  final OutputProfile profile;
  final bool subtitles;
  final bool allowAutomatic;
  final String? language;
  final SubtitleFormat subtitleFormat;
  final SubtitleMode subtitleMode;
  factory OutputOptions.fromJson(Map<String, dynamic> json) => OutputOptions(
    profile: switch (json['format']) {
      'mp3' => OutputProfile.audio(json['bitrateKbps'] as int),
      'original' => OutputProfile.original(
        VideoQuality.values.byName(json['quality'] as String),
      ),
      'mp4' => OutputProfile.video(
        VideoQuality.values.byName(json['quality'] as String),
      ),
      _ => throw const FormatException('Formato de saída desconhecido.'),
    },
    subtitles: json['subtitles'] == true,
    allowAutomatic: json['allowAutomatic'] == true,
    language: json['language'] as String?,
    subtitleFormat: SubtitleFormat.values.byName(
      json['subtitleFormat'] as String,
    ),
    subtitleMode: SubtitleMode.values.byName(json['subtitleMode'] as String),
  );
  String get identity => !subtitles
      ? profile.identity
      : jsonEncode([
          profile.format,
          profile.quality?.name ?? profile.bitrate,
          'subtitles',
          language,
          allowAutomatic,
          subtitleFormat.name,
          subtitleMode.name,
        ]);

  Map<String, Object?> toJson() => {
    'format': profile.format,
    'quality': profile.quality?.name,
    'bitrateKbps': profile.bitrate,
    'subtitles': subtitles,
    'preferOfficial': true,
    'allowAutomatic': allowAutomatic,
    'language': language,
    'subtitleFormat': subtitleFormat.name,
    'subtitleMode': subtitleMode.name,
  };

  int? resolutionFor(VideoMetadata video) {
    final heights = video.heights;
    final limit = switch (profile.quality) {
      VideoQuality.original => null,
      VideoQuality.high => 1080,
      VideoQuality.medium => 720,
      VideoQuality.low => 480,
      null => 0,
    };
    return heights
        ?.where((height) => limit == null || height <= limit)
        .lastOrNull;
  }
}

enum PlanState {
  fresh('Novo'),
  valid('Já baixado e válido'),
  missing('Arquivo ausente'),
  invalid('Arquivo inválido'),
  queued('Tarefa já existente na fila'),
  reusable('Disponível para reaproveitamento'),
  conflict('Conflito de nome'),
  unavailable('Indisponível'),
  unknown('Validade desconhecida'),
  pathIssue('Destino inválido'),
  ignored('Ignorado');

  const PlanState(this.label);
  final String label;
}

typedef PathDecision = ({ConflictChoice choice, String? name});
typedef ReplacementApproval = ({
  String file,
  String fileKey,
  ArtifactStamp stamp,
});
typedef PlannedItem = ({
  CatalogItem item,
  OutputOptions options,
  PlanState state,
  WindowsPath? destination,
  WindowsPath? file,
  String? destinationKey,
  String? fileKey,
  String? physicalFileKey,
  ArtifactStamp? replacementStamp,
  ArtifactStamp? reuseStamp,
  String? folderKey,
  PathDecision decision,
  WindowsPath? reusable,
  bool useReuse,
  String? notice,
});
typedef QueueResult = ({int added, int ignored, int blocked});
typedef ReviewedGroup = ({PlanningRequest request, List<PlannedItem> plans});
typedef BatchRegistration = ({QueueResult summary, Map<int, int> jobs});

bool registrable(PlanState state) => switch (state) {
  PlanState.fresh ||
  PlanState.invalid ||
  PlanState.missing ||
  PlanState.reusable => true,
  _ => false,
};

final class PlanningRequest {
  PlanningRequest({
    required this.catalog,
    required this.destination,
    required this.global,
    required Set<int> selected,
    Map<int, OutputOptions> individual = const {},
    Map<int, PathDecision> decisions = const {},
    Map<int, ReplacementApproval>? replacements,
    Set<int> reuse = const {},
    Map<int, int> originalPositions = const {},
    this.fromWorkspace = false,
    this.folderName,
    this.folderDecision = ConflictChoice.none,
  }) : selected = Set.unmodifiable(selected),
       individual = Map.unmodifiable(individual),
       decisions = Map.unmodifiable(decisions),
       replacements = replacements == null
           ? null
           : Map.unmodifiable(replacements),
       originalPositions = Map.unmodifiable(originalPositions),
       reuse = Set.unmodifiable(reuse);
  final CatalogResult catalog;
  final WindowsPath destination;
  final String? folderName;
  final ConflictChoice folderDecision;
  final OutputOptions global;
  final Set<int> selected;
  final Map<int, OutputOptions> individual;
  final Map<int, PathDecision> decisions;
  final Map<int, ReplacementApproval>? replacements;
  final Set<int> reuse;
  final Map<int, int> originalPositions;
  final bool fromWorkspace;
}

bool selectable(CatalogItem item) =>
    item.video.id != null &&
    item.video.availability != Availability.unavailable;

final class CatalogSelection {
  final positions = <int>{};

  void all(Iterable<CatalogItem> items) =>
      positions.addAll(items.where(selectable).map((item) => item.position));

  void none() => positions.clear();

  void invert(Iterable<CatalogItem> items) {
    final previous = positions.toSet();
    none();
    all(items.where((item) => !previous.contains(item.position)));
  }

  void newOnly(Iterable<PlannedItem> plans) {
    none();
    all(
      plans
          .where((plan) => plan.state == PlanState.fresh)
          .map((plan) => plan.item),
    );
  }

  List<CatalogItem> search(Iterable<CatalogItem> items, String query) {
    final needle = query.trim().toLowerCase();
    return items
        .where(
          (item) =>
              [
                item.video.title,
                item.video.channel,
              ].nonNulls.any((value) => value.toLowerCase().contains(needle)) ||
              needle.isEmpty,
        )
        .toList();
  }
}
