import 'dart:io';
import 'dart:isolate';

import '../../domain/infrastructure/technical_log.dart';
import 'media_database.dart';

final class SqliteTechnicalLog {
  const SqliteTechnicalLog(this.path);
  final String path;
  static const capacity = 3000;
  static const retention = Duration(days: 30);

  Future<T> _use<T>(T Function(MediaDatabase) work) {
    final location = path;
    return Isolate.run(() {
      final db = MediaDatabase.open(File(location));
      try {
        return work(db);
      } finally {
        db.close();
      }
    });
  }

  Future<void> append(List<TechnicalLog> events) => _use(
    (db) => db.transaction(() {
      final connection = db.connection;
      final insert = connection.prepare('''
      INSERT INTO technical_log(recorded_at,level,component,operation,outcome,duration_ms,exit_code,queue_event)
      VALUES (?,?,?,?,?,?,?,?)
    ''');
      try {
        for (final entry in events) {
          insert.execute([
            entry.recordedAt.millisecondsSinceEpoch,
            entry.level.index,
            entry.component.index,
            entry.operation.index,
            entry.outcome.index,
            entry.durationMs,
            entry.exitCode,
            entry.queueEvent?.name,
          ]);
        }
      } finally {
        insert.close();
      }
      _prune(db);
    }),
  );

  Future<List<TechnicalLog>> page({
    LogLevel? level,
    LogComponent? component,
    String search = '',
    int offset = 0,
    int limit = 60,
  }) => _use((db) {
    _prune(db);
    final before = DateTime.now().subtract(retention).millisecondsSinceEpoch;
    final rows = db.connection.select(
      '''
      SELECT * FROM technical_log WHERE recorded_at>=? AND (? IS NULL OR level=?)
        AND (? IS NULL OR component=?) ORDER BY id DESC LIMIT ?
    ''',
      [
        before,
        level?.index,
        level?.index,
        component?.index,
        component?.index,
        capacity,
      ],
    );
    final needle = search.trim().toLowerCase();
    return rows
        .map(
          (row) => (
            recordedAt: DateTime.fromMillisecondsSinceEpoch(
              row['recorded_at'] as int,
            ),
            level: LogLevel.values[row['level'] as int],
            component: LogComponent.values[row['component'] as int],
            operation: LogOperation.values[row['operation'] as int],
            outcome: LogOutcome.values[row['outcome'] as int],
            durationMs: row['duration_ms'] as int?,
            exitCode: row['exit_code'] as int?,
            queueEvent: row['queue_event'] is String
                ? QueueLogEvent.values.byName(row['queue_event'] as String)
                : null,
          ),
        )
        .where(
          (row) =>
              needle.isEmpty ||
              renderTechnicalLog(row).toLowerCase().contains(needle),
        )
        .skip(offset.clamp(0, capacity))
        .take(limit.clamp(1, capacity))
        .toList();
  });

  Future<void> clear() =>
      _use((db) => db.connection.execute('DELETE FROM technical_log'));

  Future<void> prune() => _use(_prune);

  static void _prune(MediaDatabase db) => db.connection.execute(
    'DELETE FROM technical_log WHERE recorded_at<? OR id<=(SELECT max(id)-? FROM technical_log)',
    [DateTime.now().subtract(retention).millisecondsSinceEpoch, capacity],
  );
}
