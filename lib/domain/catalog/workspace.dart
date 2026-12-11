import '../../core/windows_path.dart';
import 'metadata.dart';
import 'planning.dart';

typedef WorkspaceRow = ({
  int id,
  int position,
  VideoMetadata video,
  String? playlistId,
  String? playlistTitle,
  int? jobId,
  bool selected,
  OutputOptions? output,
  String? destination,
  PathDecision? decision,
  bool reuse,
});

typedef WorkspaceFolder = ({
  String? destination,
  String? name,
  ConflictChoice decision,
});

typedef WorkspaceSettings = ({
  String destination,
  OutputOptions output,
  bool keepOriginal,
});

typedef WorkspaceRemoval = ({int removed, int protected});

bool selectableWorkspaceRow(WorkspaceRow row) =>
    row.jobId == null && selectable((position: row.position, video: row.video));

final class WorkspaceSnapshot {
  const WorkspaceSnapshot(
    this.settings,
    this.rows,
    this.folders,
    this.hiddenJobs, {
    this.playlistOutputs = const {},
    this.redownload = const {},
  });

  final WorkspaceSettings settings;
  final List<WorkspaceRow> rows;
  final Map<String, WorkspaceFolder> folders;
  final Set<int> hiddenJobs;
  final Map<String, OutputOptions> playlistOutputs;
  final Set<int> redownload;

  OutputOptions outputFor(WorkspaceRow row) =>
      row.output ?? playlistOutputs[row.playlistId] ?? settings.output;

  List<PlanningRequest> requests({
    required String defaultDestination,
    bool all = false,
    Set<int>? selectedIds,
    Map<int, PathDecision> decisions = const {},
    Map<int, ReplacementApproval> replacements = const {},
    void Function(int, String)? onInvalidDestination,
  }) {
    final groups =
        <
          (String?, String?, WindowsPath, String?, ConflictChoice),
          List<WorkspaceRow>
        >{};
    final destinations = <String, WindowsPath>{};
    for (final row in rows) {
      if (row.jobId != null ||
          (!all &&
              (!selectableWorkspaceRow(row) ||
                  !(selectedIds?.contains(row.id) ?? row.selected)))) {
        continue;
      }
      final folder = folders[row.playlistId];
      final destination =
          row.destination ??
          folder?.destination ??
          (settings.destination.isEmpty
              ? defaultDestination
              : settings.destination);
      final WindowsPath parsed;
      try {
        parsed = destinations.putIfAbsent(
          destination,
          () => WindowsPath.parse(destination, localOnly: true),
        );
      } on FormatException catch (error) {
        if (onInvalidDestination == null) rethrow;
        onInvalidDestination(row.id, error.message);
        continue;
      }
      final key = (
        row.playlistId,
        row.playlistTitle,
        parsed,
        folder?.name,
        folder?.decision ?? ConflictChoice.none,
      );
      (groups[key] ??= []).add(row);
    }
    return [
      for (final MapEntry(
            key: (playlist, title, destination, folder, decision),
            value: rows,
          )
          in groups.entries)
        PlanningRequest(
          catalog: CatalogResult(
            [for (final row in rows) (position: row.id, video: row.video)],
            playlistId: playlist,
            title: title,
          ),
          destination: destination,
          global: playlistOutputs[playlist] ?? settings.output,
          selected: {
            for (final row in rows)
              if (selectedIds?.contains(row.id) ?? row.selected) row.id,
          },
          originalPositions: {for (final row in rows) row.id: row.position},
          fromWorkspace: true,
          individual: {
            for (final row in rows)
              if (row.output != null) row.id: row.output!,
          },
          decisions: {
            for (final row in rows)
              row.id: ?(decisions[row.id] ?? row.decision),
          },
          replacements: replacements,
          reuse: {
            for (final row in rows)
              if (row.reuse) row.id,
          },
          folderName: folder,
          folderDecision: decision,
        ),
    ];
  }
}

abstract interface class WorkspaceRepository {
  Future<WorkspaceSnapshot> load();
  Future<int> append(CatalogResult result);
  Future<void> updateVideo(VideoMetadata video);
  Future<void> saveSettings(WorkspaceSettings settings);
  Future<void> saveFolder(String playlistId, WorkspaceFolder folder);
  Future<void> savePlaylistOutput(String playlistId, OutputOptions? output);
  Future<void> select(Set<int> selected);
  Future<void> edit(
    int id, {
    required OutputOptions? output,
    required String? destination,
    required PathDecision? decision,
    required bool reuse,
  });
  Future<void> duplicate(int id);
  Future<WorkspaceRemoval> remove({
    int? rowId,
    int? jobId,
    ({String? playlistId})? group,
    Set<int> authorized = const {},
  });
}
