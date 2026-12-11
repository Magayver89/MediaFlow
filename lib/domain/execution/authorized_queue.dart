import 'conversion_preferences.dart';
import 'execution.dart';

typedef AuthorizedBatch = ({
  int id,
  List<int> pending,
  bool keepOriginal,
  ConversionPreferences conversion,
  ExecutionIssue? issue,
});

abstract interface class AuthorizedQueue {
  Future<List<AuthorizedBatch>> pendingBatches();
  Future<AuthorizedBatch> authorize(
    List<int> ids,
    bool keepOriginal,
    ConversionPreferences conversion,
  );
  Future<void> begin(int id);
  Future<void> consumed(int batch, int job, ExecutionStage outcome);
  Future<void> pause(int id, ExecutionIssue? issue);
}
