import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_authorized_queue.dart';
import 'package:mediaflow/data/sqlite/sqlite_managed_updates.dart';
import 'package:mediaflow/data/sqlite/sqlite_technical_log.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/infrastructure/technical_log.dart';
import 'package:mediaflow/services/infrastructure/audited_process_runner.dart';
import 'package:mediaflow/services/infrastructure/infrastructure_diagnostics.dart';
import 'package:mediaflow/services/infrastructure/sanitized_diagnostic.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

const _synthetic = 'R2-marcador-sintetico-sem-credencial';
const _operational = [
  'authorized_batches',
  'authorized_batch_jobs',
  'authorized_queue_events',
  'planned_jobs',
  'artifact_path_owners',
  'artifact_attestations',
  'execution_runs',
  'staging_identities',
  'subtitle_attempts',
];

void main() {
  test(
    'sanitiza processo e exportação, preservando autorizações e publicação ao limpar logs',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mediaflow-p06-r2-privacy-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File(p.join(root.path, 'fixture.db'));
      final db = MediaDatabase.open(file);
      final now = DateTime.now().millisecondsSinceEpoch;
      try {
        db.connection.execute('''
        INSERT INTO videos (youtube_id,title) VALUES ('12345678901','Título sintético');
        INSERT INTO jobs (id,youtube_id,output_profile,output_format,quality,destination,destination_key,status,created_at,updated_at)
          VALUES (1,'12345678901','mp4','mp4','720','fixture','fixture','paused',10,10);
        INSERT INTO planned_jobs (job_id,file_key,folder_key,options,conflict,original_title)
          VALUES (1,'fixture-target','fixture','{}','none','Título sintético');
        INSERT INTO job_attempts (id,job_id,number,status,started_at,ended_at)
          VALUES (1,1,1,'interrupted',10,10);
        INSERT INTO artifacts (id,job_id,path,bytes,created_at) VALUES (1,1,'fixture-media',100,10);
        INSERT INTO artifact_path_owners VALUES ('fixture-target',1);
        INSERT INTO authorized_batches (id,authorized_at,keep_original,conversion_preferences,state)
          VALUES (1,10,0,'{}','paused');
        INSERT INTO authorized_batch_jobs (batch_id,position,job_id) VALUES (1,1,1);
      ''');
        db.connection.execute(
          'INSERT INTO artifact_attestations (artifact_id,physical_key,sha256) VALUES (1,?,?)',
          ['fixture-media-id', 'a' * 64],
        );
        db.connection.execute(
          'INSERT INTO execution_runs (attempt_id,stage,intent,updated_at) VALUES (1,?,?,10)',
          ['publishing', _synthetic],
        );
        db.connection.execute(
          'INSERT INTO staging_identities VALUES (1,?,NULL)',
          ['fixture-stage-id'],
        );
        db.connection.execute(
          '''
        INSERT INTO subtitle_attempts (id,youtube_id,job_id,format,mode,destination,intent,state,created_at,updated_at)
        VALUES (1,'12345678901',1,'srt','separate','fixture',?,'publishing',10,10)
      ''',
          [_synthetic],
        );
        db.connection.execute(
          'INSERT INTO authorized_queue_events (batch_id,job_id,event,issue,recorded_at) VALUES (1,1,?,?,?)',
          ['providerBackoff', _synthetic, now],
        );
      } finally {
        db.close();
      }

      final before = _snapshot(file);
      final log = SqliteTechnicalLog(file.path);
      final runner = AuditedProcessRunner(
        const _PrivateOutput(),
        log,
        SqliteManagedUpdates(file.path),
      );
      final report = await runner.run(
        ProcessRequest(
          executable: WindowsPath.parse(r'C:\fixture\yt-dlp.exe'),
          workingDirectory: WindowsPath.parse(r'C:\fixture'),
          arguments: [_synthetic],
        ),
      );
      expect(report.stderr, contains(_synthetic));
      expect(report.toString(), isNot(contains(_synthetic)));
      final rows = await log.page();
      expect(rows.map((event) => event.component), [
        LogComponent.ytDlp,
        LogComponent.application,
      ]);
      final diagnostic = renderSanitizedDiagnostic(
        InfrastructureReport(
          database: (
            path: _synthetic,
            sqliteVersion: '3.51.1',
            schemaVersion: 14,
            problem: null,
          ),
          settings: null,
          storage: null,
          engines: [],
        ),
        rows,
        queueActive: false,
        publicationUncertain: true,
      );
      final output = p.join(root.path, 'relatorio.txt');
      await writeSanitizedDiagnostic(output, diagnostic);
      expect(await File(output).readAsString(), isNot(contains(_synthetic)));
      final technical = MediaDatabase.open(file);
      try {
        final sqlRows = technical.connection.select(
          'SELECT * FROM technical_log',
        );
        expect(sqlRows, hasLength(2));
        expect(
          jsonEncode(sqlRows.map((row) => Map.of(row)).toList()),
          isNot(contains(_synthetic)),
        );
      } finally {
        technical.close();
      }

      final queue = SqliteAuthorizedQueue(file.path);
      final uncertain = isA<ExecutionFailure>().having(
        (error) => error.issue,
        'motivo',
        ExecutionIssue.uncertain,
      );
      await expectLater(queue.assertPublicationsSettled(), throwsA(uncertain));
      await log.clear();
      expect(await log.page(), isEmpty);
      expect(_snapshot(file), before);
      await expectLater(queue.assertPublicationsSettled(), throwsA(uncertain));
    },
    skip: !Platform.isWindows,
  );
}

String _snapshot(File file) {
  final db = MediaDatabase.open(file);
  try {
    expect(
      db.connection.select('PRAGMA integrity_check').single.values.single,
      'ok',
    );
    expect(db.connection.select('PRAGMA foreign_key_check'), isEmpty);
    return jsonEncode({
      for (final table in _operational)
        table: db.connection
            .select('SELECT * FROM $table')
            .map((row) => Map.of(row))
            .toList(),
    });
  } finally {
    db.close();
  }
}

final class _PrivateOutput implements ProcessRunner {
  const _PrivateOutput();

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async => const ProcessReport(
    ProcessOutcome.exited,
    exitCode: 1,
    stdout: _synthetic,
    stderr: _synthetic,
  );
}
