import '../../core/windows_path.dart';
import '../catalog/artifact_validation.dart';
import 'execution.dart';

typedef RemoteRepresentation = ({
  Uri endpoint,
  String validator,
  int length,
  String fingerprint,
});

typedef PartialProof = ({
  int attempt,
  String format,
  String fingerprint,
  WindowsPath file,
  ArtifactStamp stamp,
  String directoryIdentity,
});

abstract interface class PartialTransferRepository {
  Future<PartialProof?> partialFor(ExecutionPlan plan, String format);
  Future<void> recordPartial(
    ExecutionPlan plan,
    int attempt,
    PartialProof proof,
  );
}
