import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import '../support/process_fakes.dart';

final class _FakeFiles implements EngineFiles {
  _FakeFiles(this.state);
  final EngineState state;
  final requests = <(WindowsPath, WindowsPath?)>[];

  @override
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  }) async {
    requests.add((path, trustedDirectory));
    return (
      state: state,
      executable: state == EngineState.available ? path : null,
    );
  }
}

void main() {
  final path = WindowsPath.parse(r'C:\Trusted\FFmpeg\ffmpeg.exe');
  final settings = InfrastructureSettings({InfrastructurePath.ffmpeg: path});
  const ffmpeg = EngineKind.ffmpeg;

  test('sem configuração, desconhece o PATH e não executa motores', () async {
    final files = _FakeFiles(EngineState.available);
    final runner = FakeProcessRunner(
      (_) => throw StateError('Execução inesperada'),
    );
    final results = await EngineManager(
      runner,
      files,
    ).inspect(InfrastructureSettings());
    expect(
      results.map((engine) => engine.state),
      everyElement(EngineState.missing),
    );
    expect(runner.requests, isEmpty);
    expect(files.requests, isEmpty);
  });

  test(
    'descobre apenas dentro da pasta configurada e identifica a versão',
    () async {
      final root = WindowsPath.parse(r'C:\Trusted\FFmpeg');
      final files = _FakeFiles(EngineState.available);
      final runner = FakeProcessRunner(
        (_) => const ProcessReport(
          ProcessOutcome.exited,
          exitCode: 0,
          stdout: 'ffmpeg version 9.1-essentials_build-www.gyan.dev\n',
        ),
      );
      final report = await EngineManager(runner, files).inspectEngine(
        ffmpeg,
        InfrastructureSettings({InfrastructurePath.engineDirectory: root}),
      );
      expect(report.state, EngineState.available);
      expect(report.version, '9.1-essentials_build-www.gyan.dev');
      expect(files.requests.single.$2?.value, root.value);
      expect(runner.requests.single.arguments, ['-version']);
    },
  );

  for (final state in [
    EngineState.missing,
    EngineState.invalid,
    EngineState.incompatible,
    EngineState.permissionDenied,
  ]) {
    test('diagnostica $state sem executar o arquivo', () async {
      final runner = FakeProcessRunner(
        (_) => throw StateError('Execução inesperada'),
      );
      final report = await EngineManager(
        runner,
        _FakeFiles(state),
      ).inspectEngine(ffmpeg, settings);
      expect(report.state, state);
      expect(report.path, path.value);
      expect(runner.requests, isEmpty);
    });
  }

  test(
    'distingue timeout, saída incompatível, permissão e código de erro',
    () async {
      final cases = [
        (const ProcessReport(ProcessOutcome.timedOut), EngineState.timedOut),
        (
          const ProcessReport(
            ProcessOutcome.exited,
            exitCode: 0,
            stdout: 'outra ferramenta',
          ),
          EngineState.incompatible,
        ),
        (
          const ProcessReport(ProcessOutcome.startFailed, systemError: 5),
          EngineState.permissionDenied,
        ),
        (
          const ProcessReport(
            ProcessOutcome.exited,
            exitCode: 8,
            stderr: 'segredo simulado',
          ),
          EngineState.executionError,
        ),
      ];
      for (final (process, state) in cases) {
        final runner = FakeProcessRunner((_) => process);
        final report = await EngineManager(
          runner,
          _FakeFiles(EngineState.available),
        ).inspectEngine(ffmpeg, settings);
        expect(report.state, state);
        expect(report.version, isNull);
        expect(process.toString(), isNot(contains('segredo simulado')));
      }
    },
  );
}
