import '../../core/windows_path.dart';
import 'artifact_validation.dart';
import 'metadata.dart';
import 'planning.dart';
import '../execution/authorized_queue.dart';

typedef PlannedHistory = ({
  String videoId,
  String outputIdentity,
  WindowsPath destination,
  String destinationKey,
  int? bytes,
  int? height,
  int? bitrate,
  WindowsPath? artifact,
  String format,
  String? physicalKey,
  String? sha256,
  bool ambiguous,
  MediaExpectation expectation,
});
typedef ActiveReservation = ({
  String videoId,
  String outputIdentity,
  String destinationKey,
  String? fileKey,
  String? physicalFileKey,
  WindowsPath destination,
  String format,
});
typedef FolderReservation = ({String playlistId, String folderKey});
typedef PlanningRecords = ({
  List<PlannedHistory> history,
  List<ActiveReservation> active,
  List<FolderReservation> folders,
});
typedef QueuedPlan = ({int id, String title, WindowsPath? plannedFile});

abstract interface class CatalogRepository {
  Future<CatalogResult> saveMetadata(CatalogResult result);
  Future<PlanningRecords> planningRecords(Set<String> videoIds);
  Future<QueueResult> register(
    PlanningRequest request,
    List<PlannedItem> plans,
  );
  Future<List<QueuedPlan>> queued();
}

abstract interface class BatchCatalogRepository implements CatalogRepository {
  Future<BatchRegistration> registerBatch(List<ReviewedGroup> groups);
}

typedef AuthorizedRegistration = ({
  BatchRegistration registration,
  AuthorizedBatch? authorized,
});

abstract interface class AuthorizedCatalogRepository
    implements BatchCatalogRepository {
  Future<AuthorizedRegistration> registerWithAuthorization(
    List<ReviewedGroup> groups, {
    required List<int> existing,
    required bool keepOriginal,
    int? accessRevision,
  });
}
