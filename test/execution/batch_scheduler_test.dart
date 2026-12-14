import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/execution/queue_limits.dart';
import 'package:mediaflow/services/execution/batch_scheduler.dart';

const _done = (stage: ExecutionStage.done, issue: null);
const _cancelled = (
  stage: ExecutionStage.cancelled,
  issue: ExecutionIssue.cancelled,
);

Future<void> _until(bool Function() predicate) async {
  for (var attempt = 0; attempt < 1000; attempt++) {
    if (predicate()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('O escalonador não chegou ao estado esperado.');
}

void main() {
  for (final waiting in [false, true]) {
    test(
      'ordena pausa e retomada individual ${waiting ? 'antes do despacho' : 'durante confirmação'}',
      () async {
        final control = BatchControl();
        final hold = Completer<void>();
        final confirmPause = Completer<void>();
        final reached = Completer<void>();
        final runs = <int>[];
        final actions = <String>[];
        final id = waiting ? 2 : 1;
        final scheduler = BatchScheduler(
          const QueueLimits(),
          control,
          (worker) async {
            runs.add(worker.id);
            if (worker.id != 1 || runs.length > 1) return _done;
            final interrupted = Completer<void>();
            worker.cancellation.listen(interrupted.complete);
            await Future.any([hold.future, interrupted.future]);
            return worker.cancellation.isCancelled ? _cancelled : _done;
          },
          (job, _, command) async {
            if (job != id || command != ItemCommand.pause) return;
            reached.complete();
            await confirmPause.future;
            actions.add('pausado');
          },
          resumeItem: (_) async => actions.add('retomado'),
        );
        final execution = scheduler.run([1, 2]);
        control.pauseItem(id);
        await reached.future;
        control.resumeItem(id);
        confirmPause.complete();
        hold.complete();
        expect(await execution, [_done, _done]);
        expect(actions, ['pausado', 'retomado']);
        expect(runs, waiting ? [1, 2] : [1, 1, 2]);
      },
    );
  }

  test(
    'cancelamento durante confirmação da pausa permanece terminal',
    () async {
      final control = BatchControl();
      final reached = Completer<void>();
      final confirmPause = Completer<void>();
      final settled = <ItemCommand?>[];
      final scheduler = BatchScheduler(
        const QueueLimits(),
        control,
        (worker) async {
          if (worker.id == 2) return _done;
          final interrupted = Completer<void>();
          worker.cancellation.listen(interrupted.complete);
          await interrupted.future;
          return _cancelled;
        },
        (id, _, command) async {
          if (id != 1) return;
          if (command == ItemCommand.pause) {
            reached.complete();
            await confirmPause.future;
          }
          settled.add(command);
        },
      );
      final execution = scheduler.run([1, 2]);
      control.pauseItem(1);
      await reached.future;
      control.cancelItem(1);
      control.resumeItem(1);
      confirmPause.complete();
      expect(await execution, [_cancelled, _done]);
      expect(settled, [ItemCommand.pause, ItemCommand.cancel]);
    },
  );

  for (final (limit, count) in [(1, 50), (2, 63), (3, 50), (4, 63), (5, 50)]) {
    test(
      'despacha $count itens autorizados com $limit vagas independentes',
      () async {
        final ids = List.generate(count, (i) => i + 1);
        final transfers = {for (final id in ids) id: Completer<void>()};
        final process = Completer<void>();
        final started = <int>[];
        final finishedTransfers = <int>[];
        final settlements = <int>[];
        var converting = 0;
        var maxConverting = 0;
        var maxTransfers = 0;

        final queue = BatchScheduler(
          QueueLimits(downloads: limit),
          BatchControl(),
          (worker) async {
            started.add(worker.id);
            final active = started.length - finishedTransfers.length;
            if (active > maxTransfers) maxTransfers = active;
            await transfers[worker.id]!.future;
            finishedTransfers.add(worker.id);
            worker.transferComplete();
            await worker.beginProcessing();
            converting++;
            if (converting > maxConverting) maxConverting = converting;
            await process.future;
            converting--;
            return _done;
          },
          (id, _, _) async => settlements.add(id),
        );
        final result = queue.run(ids);
        await _until(() => started.length == limit);
        expect(started, ids.take(limit));
        expect(count - started.length, count - limit);
        transfers[limit]!.complete();
        await _until(() => started.length == limit + 1 && converting == 1);
        expect(finishedTransfers.single, limit);
        expect(started.last, limit + 1);
        expect(settlements, isEmpty);
        for (final entry in transfers.entries) {
          if (entry.key != limit) entry.value.complete();
        }
        await _until(() => finishedTransfers.length >= limit + 1);
        expect(maxTransfers, limit);
        expect(maxConverting, 1);
        expect(started.length, lessThanOrEqualTo(2 * limit + 1));
        process.complete();
        expect(await result, hasLength(count));
        expect(started, ids);
        expect(settlements.toSet(), ids.toSet());
        expect(settlements.first, limit);
      },
    );
  }

  test('pausa impede despachos e espera publicação em ponto seguro', () async {
    final control = BatchControl();
    final publishing = Completer<void>();
    final release = Completer<void>();
    final seen = <int>[];
    final paused = <int>[];
    final scheduler = BatchScheduler(
      const QueueLimits(downloads: 2),
      control,
      (worker) async {
        seen.add(worker.id);
        if (worker.id == 1) {
          await worker.beginProcessing();
          worker.beginPublication();
          publishing.complete();
          await release.future;
          expect(worker.cancellation.isCancelled, isFalse);
          return _done;
        }
        final cancelled = Completer<void>();
        worker.cancellation.listen(cancelled.complete);
        await cancelled.future;
        return _cancelled;
      },
      (id, _, interruption) async {
        if (interruption == ItemCommand.pause) paused.add(id);
      },
    );
    final pending = scheduler.run([1, 2, 3, 4]);
    await publishing.future;
    control.pause();
    control.stop();
    await _until(() => paused.isNotEmpty);
    expect(seen.take(2), [1, 2]);
    expect(seen, isNot(contains(4)));
    expect(paused, contains(2));
    release.complete();
    expect(await pending, [_done]);
  });

  test(
    'cancelamento individual libera vaga, bloqueio global impede despachos',
    () async {
      final control = BatchControl();
      final seen = <int>[];
      final hold = Completer<void>();
      final finished = <(int, ItemCommand?)>[];
      final scheduler = BatchScheduler(
        const QueueLimits(downloads: 2),
        control,
        (worker) async {
          seen.add(worker.id);
          if (worker.id == 3) {
            return (
              stage: ExecutionStage.blocked,
              issue: ExecutionIssue.authentication,
            );
          }
          final cancelled = Completer<void>();
          worker.cancellation.listen(cancelled.complete);
          await Future.any([hold.future, cancelled.future]);
          return worker.cancellation.isCancelled ? _cancelled : _done;
        },
        (id, result, interruption) async => finished.add((id, interruption)),
      );
      final run = scheduler.run([1, 2, 3, 4, 5]);
      await _until(() => seen.length == 2);
      control.cancelItem(1);
      final results = await run;
      expect(seen, [1, 2, 3]);
      expect(results.map((item) => item.issue), [
        ExecutionIssue.cancelled,
        ExecutionIssue.authentication,
      ]);
      expect(
        finished,
        containsAll([(1, ItemCommand.cancel), (2, ItemCommand.pause)]),
      );
    },
  );
}
