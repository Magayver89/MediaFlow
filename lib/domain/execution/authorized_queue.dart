import 'conversion_preferences.dart';
import 'execution.dart';
import 'queue_limits.dart';

typedef AuthorizedBatch = ({
  int id,
  List<int> pending,
  bool keepOriginal,
  ConversionPreferences conversion,
  ExecutionIssue? issue,
});

typedef QueueGroup = ({
  int batchId,
  String? playlistId,
  String? title,
  int total,
  int succeeded,
  Set<int> jobs,
});

typedef QueueOverview = ({
  int id,
  List<QueueGroup> groups,
  QueueLimits configured,
  QueueLimits effective,
  DateTime? retryNotBefore,
});

enum QueueInterruption { paused, cancelled, interrupted }

typedef QueueHistoryEvent = ({
  int batch,
  int? position,
  int? attempt,
  String? encoder,
  bool reusedOrigin,
  String? title,
  String? playlist,
  String event,
  ExecutionIssue? issue,
  int recordedAt,
});

abstract interface class AuthorizedQueue {
  Future<List<AuthorizedBatch>> pendingBatches();
  Future<AuthorizedBatch> authorize(
    List<int> ids,
    bool keepOriginal,
    ConversionPreferences conversion, {
    QueueLimits configured = const QueueLimits(),
    QueueLimits effective = const QueueLimits(),
  });
  Future<QueueOverview?> overview({int? id});
  Future<List<QueueGroup>> latestGroups();
  Future<int?> retrySource(int job);
  Future<int?> releaseItem(int job);
  Future<void> cancelPending(int job);
  Future<int?> reserveRetry(int batch, int job);
  Future<void> blockUntil(int batch, DateTime time);
  Future<DateTime?> providerBlockedUntil();
  Future<void> holdItem(int batch, int job, {required bool individual});
  Future<void> markInterruption(int batch, int job, QueueInterruption action);
  Future<void> recoverAttempts();
  Future<void> assertPublicationsSettled();
  Future<void> begin(int id);
  Future<void> consumed(
    int batch,
    int job,
    ExecutionStage outcome, {
    ExecutionIssue? issue,
  });
  Future<void> pause(int id, ExecutionIssue? issue);
}
