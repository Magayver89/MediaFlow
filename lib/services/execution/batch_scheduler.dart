import 'dart:async';
import 'dart:collection';

import '../../domain/execution/execution.dart';
import '../../domain/execution/queue_limits.dart';
import '../process/process_runner.dart';

enum BatchCommand { pause, stop }

enum ItemCommand { pause, cancel }

final class BatchControl {
  BatchCommand? _command;
  int? batchId;
  final _batchListeners = <void Function(BatchCommand)>{};
  final _itemListeners = <void Function(int, ItemCommand)>{};
  final _resumeListeners = <void Function(int)>{};
  final _itemCommands = <int, ItemCommand>{};

  BatchCommand? get command => _command;
  ItemCommand? itemCommand(int id) => _itemCommands[id];

  void pause() => _request(BatchCommand.pause);
  void stop() => _request(BatchCommand.stop);

  void _request(BatchCommand value) {
    if (_command == value || _command == BatchCommand.stop) return;
    _command = value;
    for (final listener in List.of(_batchListeners)) {
      listener(value);
    }
  }

  void pauseItem(int id) => _requestItem(id, ItemCommand.pause);
  void cancelItem(int id) => _requestItem(id, ItemCommand.cancel);

  void _requestItem(int id, ItemCommand value) {
    if (_itemCommands[id] == ItemCommand.cancel) return;
    _itemCommands[id] = value;
    for (final listener in List.of(_itemListeners)) {
      listener(id, value);
    }
  }

  void resumeItem(int id) {
    if (_itemCommands[id] != ItemCommand.pause) return;
    _itemCommands.remove(id);
    for (final listener in List.of(_resumeListeners)) {
      listener(id);
    }
  }
}

enum _WorkerStage { transfer, waiting, processing, publishing }

final class BatchWorker {
  BatchWorker._(this.id, this._scheduler);
  final int id;
  final BatchScheduler _scheduler;
  final cancellation = ProcessCancellation();
  _WorkerStage _stage = _WorkerStage.transfer;
  Completer<void>? _processing;
  ItemCommand? interruption;
  Future<void>? _interruptionWrite;
  bool retryRequested = false;
  bool _finishAfterBlock = false;

  bool get processingMustWait =>
      _scheduler._processing >= _scheduler.limits.processing;
  bool get dispatchBlocked =>
      _scheduler.issue != null ||
      _scheduler._error != null ||
      _scheduler.control.command != null;

  Future<void> beginProcessing() => _scheduler._beginProcessing(this);

  void transferComplete() => _scheduler._releaseTransfer(this);

  void beginPublication() => _stage = _WorkerStage.publishing;
  void endPublication() {
    if (_stage == _WorkerStage.publishing) _stage = _WorkerStage.processing;
  }

  bool noteRateLimit({bool preserveLocalWork = false}) {
    final limited = _scheduler._noteRateLimit(
      id,
      exempt: preserveLocalWork ? this : null,
    );
    if (limited && preserveLocalWork) _finishAfterBlock = true;
    return limited;
  }

  Future<void> reserveSpace(
    String volume,
    int bytes,
    Future<void> Function(int) verify,
  ) => _scheduler._reserveSpace(this, volume, bytes, verify);

  void reportIssue(ExecutionIssue issue, {bool preserveLocalWork = false}) {
    if (issue.stopsBatch && preserveLocalWork) _finishAfterBlock = true;
    _scheduler._block(issue, exempt: preserveLocalWork ? this : null);
  }

  void _interrupt(ItemCommand command) {
    if (_stage == _WorkerStage.publishing ||
        interruption == ItemCommand.cancel ||
        interruption == command) {
      return;
    }
    interruption = command;
    final persist = _scheduler.persistInterruption;
    if (persist != null) {
      final previous = _interruptionWrite;
      _interruptionWrite =
          Future<void>.sync(() async {
            await previous;
            await persist(id, command);
          }).then(
            (_) {
              if (_stage != _WorkerStage.publishing) _signalCancellation();
            },
            onError: (Object error, StackTrace stack) {
              if (_stage != _WorkerStage.publishing) _signalCancellation();
              _scheduler._fail(error, stack);
            },
          );
      return;
    }
    _signalCancellation();
  }

  void _signalCancellation() {
    cancellation.cancel();
    final waiting = _processing;
    if (waiting != null && !waiting.isCompleted) {
      waiting.completeError(const ExecutionFailure(ExecutionIssue.cancelled));
    }
  }
}

typedef BatchWork = Future<ExecutionResult> Function(BatchWorker worker);
typedef BatchItemSettled =
    Future<void> Function(
      int id,
      ExecutionResult result,
      ItemCommand? interruption,
    );

/// Uma única instância usa este escalonador sob a trava do perfil.
/// Vagas de transferência e processamento são independentes. O número de
/// tentativas residentes também tem limite, incluindo as que aguardam FFmpeg.
final class BatchScheduler {
  BatchScheduler(
    this.limits,
    this.control,
    this._work,
    this._settled, {
    this.resumeItem,
    this.persistInterruption,
  });
  final QueueLimits limits;
  final BatchControl control;
  final BatchWork _work;
  final BatchItemSettled _settled;
  final Future<void> Function(int)? resumeItem;
  final Future<void> Function(int, ItemCommand)? persistInterruption;
  final _active = <int, BatchWorker>{};
  final _waiting = Queue<BatchWorker>();
  final _results = <int, ExecutionResult>{};
  final _done = Completer<List<ExecutionResult>>();
  final _paused = <int>{};
  final _itemWrites = <int, Future<void>>{};
  final _limited = <int, DateTime>{};
  final _space = <int, (String, int)>{};
  var _spaceChanged = Completer<void>();
  late final List<int> _order;
  var _processing = 0;
  var _transfers = 0;
  var _notifying = 0;
  var _advanceScheduled = false;
  Object? _error;
  StackTrace? _errorStack;
  ExecutionIssue? issue;
  int get _residentLimit => 2 * limits.downloads + limits.processing;

  Future<List<ExecutionResult>> run(List<int> jobs) async {
    _order = jobs.toSet().toList(growable: false);
    control._batchListeners.add(_onBatchCommand);
    control._itemListeners.add(_onItemCommand);
    control._resumeListeners.add(_onResume);
    try {
      _advance();
      return await _done.future;
    } finally {
      control._batchListeners.remove(_onBatchCommand);
      control._itemListeners.remove(_onItemCommand);
      control._resumeListeners.remove(_onResume);
    }
  }

  void _onBatchCommand(BatchCommand command) {
    for (final worker in _active.values) {
      if (command == BatchCommand.stop ||
          worker._stage == _WorkerStage.transfer ||
          worker._stage == _WorkerStage.waiting) {
        worker._interrupt(ItemCommand.pause);
      }
    }
    _schedule();
  }

  void _onItemCommand(int id, ItemCommand command) {
    if (!_order.contains(id) || _results.containsKey(id)) return;
    final worker = _active[id];
    if (worker != null) {
      worker._interrupt(command);
    } else if (command == ItemCommand.pause) {
      _paused.add(id);
      _persistItem(
        id,
        () => _settled(id, const (
          stage: ExecutionStage.cancelled,
          issue: ExecutionIssue.cancelled,
        ), command),
      );
    } else {
      _paused.remove(id);
      const result = (
        stage: ExecutionStage.cancelled,
        issue: ExecutionIssue.cancelled,
      );
      _results[id] = result;
      _persistItem(id, () => _settled(id, result, command));
    }
    _schedule();
  }

  void _onResume(int id) {
    final worker = _active[id];
    if (worker?.interruption == ItemCommand.pause) {
      worker!.retryRequested = true;
    } else if (_paused.contains(id)) {
      _persistItem(id, () async {
        if (control.itemCommand(id) != null) return;
        await resumeItem?.call(id);
        if (control.itemCommand(id) == null) _paused.remove(id);
      });
    }
  }

  void _persistItem(int id, Future<void> Function() action) {
    final previous = _itemWrites[id];
    _notifying++;
    late final Future<void> write;
    write = Future<void>.microtask(() async {
      try {
        await previous;
        if (_error == null) await action();
      } catch (error, stack) {
        _fail(error, stack);
      } finally {
        if (identical(_itemWrites[id], write)) _itemWrites.remove(id);
        _notifying--;
        _schedule();
      }
    });
    _itemWrites[id] = write;
  }

  void _schedule() {
    if (_advanceScheduled) return;
    _advanceScheduled = true;
    scheduleMicrotask(() {
      _advanceScheduled = false;
      _advance();
    });
  }

  void _advance() {
    if (_done.isCompleted) return;
    if (control.command == null && _error == null) {
      while (_processing < limits.processing && _waiting.isNotEmpty) {
        final worker = _waiting.removeFirst();
        if (worker.cancellation.isCancelled ||
            (issue != null && !worker._finishAfterBlock)) {
          continue;
        }
        worker._stage = _WorkerStage.processing;
        _processing++;
        worker._processing!.complete();
      }
    }
    if (control.command == null && issue == null && _error == null) {
      for (final id in _order) {
        if (_transfers >= limits.downloads ||
            _active.length >= _residentLimit) {
          break;
        }
        if (_results.containsKey(id) ||
            _active.containsKey(id) ||
            _paused.contains(id)) {
          continue;
        }
        final command = control.itemCommand(id);
        if (command != null) {
          _onItemCommand(id, command);
          continue;
        }
        final worker = BatchWorker._(id, this);
        _active[id] = worker;
        _transfers++;
        unawaited(_execute(worker));
      }
    }
    if (_active.isEmpty && _notifying == 0) {
      if (_error case final error?) {
        _done.completeError(error, _errorStack);
      } else {
        _done.complete([for (final id in _order) ?_results[id]]);
      }
    }
  }

  Future<void> _beginProcessing(BatchWorker worker) {
    _releaseTransfer(worker);
    if (worker._stage != _WorkerStage.waiting || worker._processing != null) {
      throw StateError('A vaga de processamento já foi solicitada.');
    }
    if (worker.cancellation.isCancelled ||
        control.command != null ||
        (issue != null && !worker._finishAfterBlock) ||
        _error != null) {
      worker._interrupt(ItemCommand.pause);
      return Future.error(const ExecutionFailure(ExecutionIssue.cancelled));
    }
    final pending = worker._processing = Completer<void>();
    _waiting.add(worker);
    _schedule();
    return pending.future;
  }

  void _releaseTransfer(BatchWorker worker) {
    if (worker._stage != _WorkerStage.transfer) return;
    _transfers--;
    worker._stage = _WorkerStage.waiting;
    _schedule();
  }

  Future<void> _reserveSpace(
    BatchWorker worker,
    String volume,
    int bytes,
    Future<void> Function(int) verify,
  ) async {
    while (!worker.cancellation.isCancelled) {
      final held = _space.entries
          .where((slot) => slot.key != worker.id && slot.value.$1 == volume)
          .fold(0, (sum, slot) => sum + slot.value.$2);
      _space[worker.id] = (volume, bytes);
      try {
        await verify(held + bytes);
        return;
      } on ExecutionFailure catch (error) {
        _releaseSpace(worker.id);
        if (error.issue != ExecutionIssue.diskFull || held == 0) rethrow;
        if (!_space.values.any((slot) => slot.$1 == volume)) continue;
        final changed = _spaceChanged.future;
        final cancelled = Completer<void>();
        final detach = worker.cancellation.listen(cancelled.complete);
        try {
          await Future.any([changed, cancelled.future]);
        } finally {
          detach();
        }
      }
    }
    throw const ExecutionFailure(ExecutionIssue.cancelled);
  }

  void _releaseSpace(int id) {
    if (_space.remove(id) == null) return;
    _spaceChanged.complete();
    _spaceChanged = Completer<void>();
  }

  bool _noteRateLimit(int job, {BatchWorker? exempt}) {
    final now = DateTime.now();
    _limited.removeWhere(
      (_, at) => now.difference(at) > const Duration(seconds: 30),
    );
    _limited[job] = now;
    if (_limited.length < 2) return false;
    _block(ExecutionIssue.providerLimit, exempt: exempt);
    return true;
  }

  Future<void> _execute(BatchWorker worker) async {
    final id = worker.id;
    try {
      final result = await _work(worker);
      await worker._interruptionWrite;
      if (result.issue case final stop?) _block(stop);
      final interruption = result.stage == ExecutionStage.cancelled
          ? worker.interruption
          : null;
      if (interruption != ItemCommand.pause) {
        _results[id] = result;
      } else if (!worker.retryRequested) {
        _paused.add(id);
      }
      await _settled(id, result, interruption);
      if (interruption == ItemCommand.pause) {
        if (control.itemCommand(id) == ItemCommand.cancel) {
          await worker._interruptionWrite;
          await _settled(id, result, ItemCommand.cancel);
          _paused.remove(id);
          _results[id] = result;
        } else if (worker.retryRequested && control.itemCommand(id) == null) {
          await resumeItem?.call(id);
          _paused.remove(id);
        }
      }
    } catch (error, stack) {
      _fail(error, stack);
    } finally {
      _releaseSpace(id);
      _active.remove(id);
      _waiting.remove(worker);
      switch (worker._stage) {
        case _WorkerStage.transfer:
          _transfers--;
        case _WorkerStage.processing || _WorkerStage.publishing:
          _processing--;
        case _WorkerStage.waiting:
          break;
      }
      _schedule();
    }
  }

  void _fail(Object error, StackTrace stack) {
    _error ??= error;
    _errorStack ??= stack;
    _onBatchCommand(BatchCommand.stop);
  }

  void _block(ExecutionIssue reason, {BatchWorker? exempt}) {
    if (!reason.stopsBatch || issue != null) return;
    issue = reason;
    for (final worker in _active.values) {
      if (worker != exempt) worker._interrupt(ItemCommand.pause);
    }
    _schedule();
  }
}
