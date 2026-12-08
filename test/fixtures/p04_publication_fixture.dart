import 'dart:convert';
import 'dart:io';

import 'package:mediaflow/data/sqlite/sqlite_execution_repository.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/execution/windows_publication.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

import '../support/execution_fakes.dart';

Future<void> main(List<String> args) async {
  final database = args[0];
  final job = int.parse(args[1]);
  final barrier = args[2];
  final runner = FixtureMediaRunner()..convertedContent = 'mídia nova Windows';
  final pipeline = ExecutionPipeline(
    SqliteExecutionRepository(database),
    FixtureEngineSettings(),
    EngineManager(runner, FixtureEngineFiles()),
    runner,
    p.join(p.dirname(database), 'execution.lock'),
    publication: WindowsPublication(
      onCheckpoint: (checkpoint) async {
        if (checkpoint.name != barrier) return;
        stdout.writeln(jsonEncode({'barrier': checkpoint.name, 'pid': pid}));
        await stdout.flush();
        final command = await stdin
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first;
        if (command != 'continuar') {
          throw StateError('Comando inesperado na barreira.');
        }
      },
    ),
  );
  final output = (await pipeline.run(
    [job],
    ProcessCancellation(),
    keepOriginal: false,
    onProgress: (_) {},
    onChange: () {},
  )).single;
  stdout.writeln(
    jsonEncode({'result': output.stage.name, 'issue': output.issue?.name}),
  );
  await stdout.flush();
}
