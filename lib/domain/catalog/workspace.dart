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

final class WorkspaceSnapshot {
  const WorkspaceSnapshot(
    this.settings,
    this.rows,
    this.folders,
    this.hiddenJobs,
  );

  final WorkspaceSettings settings;
  final List<WorkspaceRow> rows;
  final Map<String, WorkspaceFolder> folders;
  final Set<int> hiddenJobs;

  List<PlanningRequest> requests({
    required String defaultDestination,
    bool all = false,
  }) {
    final groups =
        <
          (String?, String?, String, String?, ConflictChoice),
          List<WorkspaceRow>
        >{};
    for (final row in rows) {
      if (row.jobId != null || (!all && !row.selected)) continue;
      final folder = folders[row.playlistId];
      final destination =
          row.destination ??
          folder?.destination ??
          (settings.destination.isEmpty
              ? defaultDestination
              : settings.destination);
      final key = (
        row.playlistId,
        row.playlistTitle,
        destination,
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
          destination: WindowsPath.parse(destination, localOnly: true),
          global: settings.output,
          selected: {
            for (final row in rows)
              if (row.selected) row.id,
          },
          originalPositions: {for (final row in rows) row.id: row.position},
          fromWorkspace: true,
          individual: {
            for (final row in rows)
              if (row.output != null) row.id: row.output!,
          },
          decisions: {
            for (final row in rows)
              if (row.decision != null) row.id: row.decision!,
          },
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
  Future<void> select(Set<int> selected);
  Future<void> edit(
    int id, {
    required OutputOptions? output,
    required String? destination,
    required PathDecision? decision,
    required bool reuse,
  });
  Future<void> duplicate(int id);
  Future<void> remove({int? rowId, int? jobId, Set<int> authorized = const {}});
}
