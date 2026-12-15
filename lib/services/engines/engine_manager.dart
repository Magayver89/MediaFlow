import 'package:path/path.dart' as p;
import '../../core/windows_path.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../process/process_runner.dart';

enum EngineState {
  available('Disponível'),
  missing('Ausente'),
  invalid('Inválido'),
  incompatible('Incompatível'),
  permissionDenied('Sem permissão'),
  timedOut('Tempo esgotado'),
  executionError('Falha de execução'),
  cancelled('Cancelado');

  const EngineState(this.description);
  final String description;
}

typedef EngineProbe = ({EngineState state, WindowsPath? executable});
typedef EngineStatus = ({
  EngineKind kind,
  EngineState state,
  String? path,
  String? version,
});

abstract interface class EngineFiles {
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  });
}

final class EngineManager {
  EngineManager(
    this._runner,
    this._files, {
    this.timeout = const Duration(seconds: 15),
  });

  final ProcessRunner _runner;
  final EngineFiles _files;
  final Duration timeout;

  Future<List<EngineStatus>> inspect(
    InfrastructureSettings settings, {
    ProcessCancellation? cancellation,
  }) => Future.wait(
    EngineKind.values.map(
      (kind) => inspectEngine(kind, settings, cancellation: cancellation),
    ),
  );

  Future<EngineProbe> resolveEngine(
    EngineKind kind,
    InfrastructureSettings settings,
  ) async {
    final manual = settings.executable(kind);
    final trusted = manual == null ? settings.engineDirectory : null;
    final configured = manual ?? _configured(kind, trusted);
    if (configured == null) {
      return (state: EngineState.missing, executable: null);
    }
    final inspected = await _files.inspect(
      configured,
      trustedDirectory: trusted,
    );
    if (settings.managed.contains(kind) &&
        inspected.executable?.identity != configured.identity) {
      return (state: EngineState.invalid, executable: null);
    }
    return inspected;
  }

  WindowsPath? _configured(EngineKind kind, WindowsPath? directory) =>
      directory == null
      ? null
      : WindowsPath.parse(p.windows.join(directory.value, kind.executable));

  Future<EngineStatus> inspectEngine(
    EngineKind kind,
    InfrastructureSettings settings, {
    ProcessCancellation? cancellation,
  }) async {
    final configured =
        settings.executable(kind) ??
        _configured(kind, settings.engineDirectory);
    EngineStatus result(EngineState state, [String? version]) =>
        (kind: kind, state: state, path: configured?.value, version: version);
    if (cancellation?.isCancelled ?? false) {
      return result(EngineState.cancelled);
    }
    if (configured == null) return result(EngineState.missing);
    final probe = await resolveEngine(kind, settings);
    final executable = probe.executable;
    if (executable == null) return result(probe.state);

    final output = await _runner.run(
      ProcessRequest(
        executable: executable,
        workingDirectory: WindowsPath.parse(
          p.windows.dirname(executable.value),
          localOnly: true,
        ),
        timeout: timeout,
        arguments: switch (kind) {
          EngineKind.ytDlp => const [
            '--ignore-config',
            '--no-plugin-dirs',
            '--version',
          ],
          EngineKind.ffmpeg || EngineKind.ffprobe => const ['-version'],
          EngineKind.deno => const ['--version'],
        },
      ),
      cancellation: cancellation,
    );
    switch (output.outcome) {
      case ProcessOutcome.timedOut:
        return result(EngineState.timedOut);
      case ProcessOutcome.cancelled:
        return result(EngineState.cancelled);
      case ProcessOutcome.startFailed:
        return result(switch (output.systemError) {
          2 || 3 => EngineState.missing,
          5 || 740 => EngineState.permissionDenied,
          193 || 216 => EngineState.incompatible,
          _ => EngineState.executionError,
        });
      case ProcessOutcome.exited:
        if (output.exitCode != 0) return result(EngineState.executionError);
        final expression = switch (kind) {
          EngineKind.ytDlp =>
            r'^(\d{4}\.\d{1,2}\.\d{1,2}(?:[.+-][a-zA-Z0-9._+-]+)?)\s*$',
          EngineKind.ffmpeg =>
            r'^ffmpeg version ([0-9a-zA-Z._+-]{1,96})(?:\s|$)',
          EngineKind.ffprobe =>
            r'^ffprobe version ([0-9a-zA-Z._+-]{1,96})(?:\s|$)',
          EngineKind.deno =>
            r'^deno (\d+\.\d+\.\d+(?:-[a-zA-Z0-9._+-]+)?)(?:\s|$)',
        };
        final version =
            RegExp(
              expression,
              multiLine: true,
            ).firstMatch(output.stdout)?.group(1) ??
            RegExp(
              expression,
              multiLine: true,
            ).firstMatch(output.stderr)?.group(1);
        return version == null
            ? result(EngineState.incompatible)
            : result(EngineState.available, version);
    }
  }
}
