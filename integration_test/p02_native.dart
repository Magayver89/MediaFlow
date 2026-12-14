import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mediaflow/core/database_startup.dart';
import 'package:mediaflow/core/mediaflow_app.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/features/settings/diagnostics_panel.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/engines/windows_engine_files.dart';
import 'package:mediaflow/services/infrastructure/infrastructure_diagnostics.dart';
import 'package:mediaflow/services/infrastructure/windows_storage_probe.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:mediaflow/services/process/windows_process_runner.dart';
import 'package:path/path.dart' as p;

String _findDart() {
  final explicit = Platform.environment['MEDIAFLOW_P02_DART'];
  if (explicit != null) return explicit;
  for (final entry in (Platform.environment['PATH'] ?? '').split(';')) {
    if (entry.isEmpty) continue;
    final file = File(p.join(entry, 'cache', 'dart-sdk', 'bin', 'dart.exe'));
    if (file.existsSync()) return file.absolute.path;
  }
  throw StateError('Informe MEDIAFLOW_P02_DART com o caminho para dart.exe.');
}

File _findFixture() {
  var directory = Directory(Platform.resolvedExecutable).parent;
  while (true) {
    final fixture = File(
      p.join(directory.path, 'test', 'fixtures', 'process_fixture.dart'),
    );
    if (fixture.existsSync()) return fixture;
    if (directory.parent.path == directory.path) break;
    directory = directory.parent;
  }
  throw StateError('Fixture do ProcessRunner indisponível.');
}

final _kernel = ffi.DynamicLibrary.open('kernel32.dll');
final _openProcess = _kernel
    .lookupFunction<
      ffi.IntPtr Function(ffi.Uint32, ffi.Int32, ffi.Uint32),
      int Function(int, int, int)
    >('OpenProcess');
final _waitForProcess = _kernel
    .lookupFunction<
      ffi.Uint32 Function(ffi.IntPtr, ffi.Uint32),
      int Function(int, int)
    >('WaitForSingleObject');
final _closeHandle = _kernel
    .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
      'CloseHandle',
    );

Future<void> _deleteFixtureDirectory(Directory directory) async {
  final elapsed = Stopwatch()..start();
  while (true) {
    try {
      await directory.delete(recursive: true);
      return;
    } on PathNotFoundException {
      if (!await directory.exists()) return;
      rethrow;
    } on FileSystemException catch (error) {
      final errorCode = error.osError?.errorCode;
      if ((errorCode != 32 && errorCode != 33) ||
          elapsed.elapsed >= const Duration(seconds: 2)) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
}

void registerP02NativeTests() => group('Infraestrutura P02', () {
  late Directory temp;
  late File fixture;
  late WindowsProcessRunner runner;
  late WindowsPath dart;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('mediaflow ação com espaços-');
    fixture = _findFixture().copySync(
      p.join(temp.path, 'processo de teste.dart'),
    );
    dart = WindowsPath.parse(_findDart(), localOnly: true);
    runner = WindowsProcessRunner();
  });
  tearDown(() => _deleteFixtureDirectory(temp));

  ProcessRequest request(
    List<String> args, {
    Duration timeout = const Duration(seconds: 15),
    int outputLimit = 65536,
  }) => ProcessRequest(
    executable: dart,
    workingDirectory: WindowsPath.parse(temp.path),
    arguments: [fixture.path, ...args],
    timeout: timeout,
    outputLimit: outputLimit,
  );

  testWidgets(
    'preserva argumentos, Unicode e canais separados na execução nativa',
    (tester) async {
      await tester.runAsync(() async {
        const args = [
          'ação com espaço',
          '',
          r'& | ^ %PATH% ! > < ;',
          r'c:\fim\',
          r'duas\"aspas"',
          'sigilo-fictício',
        ];
        final received = <OutputChannel, StringBuffer>{
          OutputChannel.stdout: StringBuffer(),
          OutputChannel.stderr: StringBuffer(),
        };
        final report = await runner.run(
          request(['echo', ...args]),
          onOutput: (chunk) {
            received[chunk.channel]!.write(chunk.text);
          },
        );
        expect(report.outcome, ProcessOutcome.exited);
        expect(report.exitCode, 0);
        expect(jsonDecode(report.stdout), args);
        expect(report.stderr, contains('ação em São Paulo'));
        expect(received[OutputChannel.stdout].toString(), report.stdout);
        expect(received[OutputChannel.stderr].toString(), report.stderr);
        expect(report.toString(), isNot(contains('sigilo-fictício')));
      });
    },
  );

  testWidgets(
    'drena saídas volumosas em ambos os pipes com retenção limitada',
    (tester) async {
      await tester.runAsync(() async {
        final count = <OutputChannel, int>{};
        final report = await runner.run(
          request(['volume'], outputLimit: 2048),
          onOutput: (chunk) {
            count.update(
              chunk.channel,
              (total) => total + chunk.text.length,
              ifAbsent: () => chunk.text.length,
            );
          },
        );
        expect(report.outcome, ProcessOutcome.exited);
        expect(report.exitCode, 0);
        expect(report.truncated, isTrue);
        expect(report.stdout.length, lessThanOrEqualTo(2048));
        expect(report.stderr.length, lessThanOrEqualTo(2048));
        expect(count[OutputChannel.stdout], greaterThan(350000));
        expect(count[OutputChannel.stderr], greaterThan(350000));
      });
    },
  );

  testWidgets(
    'distingue executável ausente, diretório inválido, saída não zero e timeout',
    (tester) async {
      await tester.runAsync(() async {
        final absent = await runner.run(
          ProcessRequest(
            executable: WindowsPath.parse(p.join(temp.path, 'ausente.exe')),
            workingDirectory: WindowsPath.parse(temp.path),
            arguments: const [],
          ),
        );
        expect(absent.outcome, ProcessOutcome.startFailed);
        expect(absent.systemError, anyOf(2, 3));
        final badDirectory = await runner.run(
          ProcessRequest(
            executable: dart,
            workingDirectory: WindowsPath.parse(
              p.join(temp.path, 'inexistente'),
            ),
            arguments: [fixture.path, 'echo'],
          ),
        );
        expect(badDirectory.outcome, ProcessOutcome.startFailed);
        final failed = await runner.run(request(['exit', '17']));
        expect(failed.outcome, ProcessOutcome.exited);
        expect(failed.exitCode, 17);
        final timed = await runner.run(
          request(['sleep'], timeout: const Duration(milliseconds: 800)),
        );
        expect(timed.outcome, ProcessOutcome.timedOut);
      });
    },
  );

  testWidgets('timeout encerra pai, filho e neto em três execuções', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (var attempt = 1; attempt <= 3; attempt++) {
        final output = StringBuffer();
        final handles = <int, int>{};
        final statesBeforeTimeout = <int>[];
        try {
          final report = await runner.run(
            request(['timeout-tree'], timeout: const Duration(seconds: 5)),
            onOutput: (chunk) {
              if (chunk.channel != OutputChannel.stdout || handles.isNotEmpty) {
                return;
              }
              output.write(chunk.text);
              final line = output.toString();
              if (!line.contains('\n')) return;
              final pids = (jsonDecode(line.trim()) as List).cast<int>();
              for (final pid in pids) {
                final handle = _openProcess(0x100000, 0, pid);
                handles[pid] = handle;
                statesBeforeTimeout.add(
                  handle == 0 ? -1 : _waitForProcess(handle, 0),
                );
              }
            },
          );
          expect(
            report.outcome,
            ProcessOutcome.timedOut,
            reason: 'Rodada $attempt',
          );
          expect(report.exitCode, isNull);
          expect(
            handles,
            hasLength(3),
            reason: 'Pai, filho e neto registraram PIDs distintos.',
          );
          expect(statesBeforeTimeout, [
            258,
            258,
            258,
          ], reason: 'Os três processos estavam vivos.');
          for (final entry in handles.entries) {
            expect(
              _waitForProcess(entry.value, 4000),
              0,
              reason:
                  'O processo ${entry.key} da rodada $attempt deve estar encerrado.',
            );
          }
        } finally {
          for (final handle in handles.values) {
            if (handle != 0) _closeHandle(handle);
          }
        }
      }
    });
  });

  testWidgets('encerra os filhos no cancelamento e também na saída natural', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final exitSignal = File.fromUri(temp.uri.resolve('exit-tree'));
      for (final cancel in [true, false]) {
        final signal = ProcessCancellation();
        final output = StringBuffer();
        int? handle;
        int? initialState;
        try {
          final result = await runner.run(
            request(cancel ? ['tree'] : ['tree-exit', exitSignal.path]),
            cancellation: signal,
            onOutput: (chunk) {
              if (chunk.channel != OutputChannel.stdout || handle != null) {
                return;
              }
              output.write(chunk.text);
              final line = output.toString();
              if (!line.contains('\n')) return;
              handle = _openProcess(0x100000, 0, int.parse(line.trim()));
              if (handle != 0) initialState = _waitForProcess(handle!, 0);
              if (cancel) {
                signal.cancel();
              } else {
                exitSignal.writeAsStringSync('exit');
              }
            },
          );
          expect(
            result.outcome,
            cancel ? ProcessOutcome.cancelled : ProcessOutcome.exited,
          );
          if (!cancel) expect(result.exitCode, 0);
          expect(initialState, 258, reason: 'Filho observado enquanto vivo.');
          expect(_waitForProcess(handle!, 4000), 0);
        } finally {
          if (handle != null && handle != 0) _closeHandle(handle!);
        }
      }
    });
  });

  testWidgets('cancelamento concorrente com saída natural não retém recursos', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final signal = ProcessCancellation();
      Timer? cancelSoon;
      final result = await runner.run(
        request(['echo']),
        cancellation: signal,
        onOutput: (chunk) {
          if (chunk.channel == OutputChannel.stdout) {
            cancelSoon ??= Timer(Duration.zero, signal.cancel);
          }
        },
      );
      cancelSoon?.cancel();
      expect(
        result.outcome,
        anyOf(ProcessOutcome.exited, ProcessOutcome.cancelled),
      );
      signal.cancel();
      expect(
        (await runner.run(request(['echo']), cancellation: signal)).outcome,
        ProcessOutcome.cancelled,
      );
      expect(
        (await runner.run(request(['echo']))).outcome,
        ProcessOutcome.exited,
      );
    });
  });

  testWidgets('o host encerra a árvore se o processo proprietário morrer', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final hostPath = p.join(
        p.dirname(Platform.resolvedExecutable),
        'MediaFlowProcessHost.exe',
      );
      final owner = await Process.start(
        dart.value,
        [fixture.path, 'owner', hostPath],
        workingDirectory: temp.path,
        runInShell: false,
      );
      unawaited(owner.stderr.drain<void>());
      final handles = <int>[];
      try {
        final message = await owner.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first
            .timeout(const Duration(seconds: 15));
        final pids = (jsonDecode(message) as List).cast<int>();
        expect(pids, hasLength(2));
        for (final pid in pids) {
          final handle = _openProcess(0x100000, 0, pid);
          expect(handle, isNot(0));
          handles.add(handle);
          expect(_waitForProcess(handle, 0), 258);
        }
        expect(owner.kill(), isTrue);
        await owner.exitCode;
        for (final handle in handles) {
          expect(_waitForProcess(handle, 4000), 0);
        }
      } finally {
        for (final handle in handles) {
          _closeHandle(handle);
        }
        owner.kill();
        await owner.exitCode;
      }
    });
  });

  testWidgets('sonda PE e destino real sem deixar arquivos de teste', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final bad = File(p.join(temp.path, 'invalid.exe'))
        ..writeAsStringSync('fixture');
      const files = WindowsEngineFiles();
      expect(
        (await files.inspect(WindowsPath.parse(bad.path))).state,
        EngineState.invalid,
      );
      expect(
        (await files.inspect(WindowsPath.parse('${bad.path}.exe'))).state,
        EngineState.missing,
      );
      expect(
        (await files.inspect(
          dart,
          trustedDirectory: WindowsPath.parse(temp.path),
        )).state,
        EngineState.invalid,
      );
      expect((await files.inspect(dart)).state, EngineState.available);
      const storage = WindowsStorageProbe();
      final content = temp.listSync().map((entry) => entry.path).toSet();
      final status = await storage.inspect(WindowsPath.parse(temp.path));
      expect(status.state, StorageState.writable);
      expect(status.availableBytes, greaterThan(0));
      expect(temp.listSync().map((entry) => entry.path).toSet(), content);
      expect(
        (await storage.inspect(
          WindowsPath.parse(p.join(temp.path, 'ausente')),
        )).state,
        StorageState.missing,
      );
    });
  });

  testWidgets(
    'diagnóstico nativo usa SQLite do pacote e mantém motores ausentes',
    (tester) async {
      await tester.runAsync(() async {
        final diagnostics = LocalInfrastructureDiagnostics(
          SqliteInfrastructureSettings(
            p.join(temp.path, 'data', 'mediaflow.db'),
          ),
          EngineManager(runner, const WindowsEngineFiles()),
          const WindowsStorageProbe(),
        );
        await diagnostics.configure(InfrastructurePath.destination, temp.path);
        final report = await diagnostics.inspect();
        expect(report.database.problem, isNull);
        expect(report.database.schemaVersion, 12);
        expect(report.database.sqliteVersion, matches(r'^3\.\d+\.\d+$'));
        expect(report.engines, hasLength(4));
        expect(
          report.engines.map((engine) => engine.state),
          everyElement(EngineState.missing),
        );
        expect(report.storage?.state, StorageState.writable);
        expect(report.ready, isFalse);
      });
    },
  );

  testWidgets('abrir o aplicativo inicia SQLite sem entrar em Configurações', (
    tester,
  ) async {
    final file = File.fromUri(temp.uri.resolve('data/mediaflow.db'));
    expect(file.existsSync(), isFalse);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appearanceRepositoryProvider.overrideWithValue(
            FileAppearanceRepository(temp),
          ),
          infrastructureSettingsProvider.overrideWithValue(
            SqliteInfrastructureSettings(file.path),
          ),
          infrastructureDiagnosticsProvider.overrideWith(
            (ref) => throw StateError(
              'Diagnóstico de motores acionado durante o início.',
            ),
          ),
        ],
        child: const MediaFlowApp(),
      ),
    );
    expect(find.text('Sua mídia, do seu jeito.'), findsOneWidget);
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(MediaFlowApp)),
    );
    expect(scope.read(databaseStartupProvider.exists), isTrue);
    final status = await tester.runAsync(
      () => scope.read(databaseStartupProvider.future),
    );
    expect(status?.problem, isNull);
    expect(status?.schemaVersion, 12);
    expect(file.existsSync(), isTrue);
  });
});
