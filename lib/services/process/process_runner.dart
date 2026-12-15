import '../../core/windows_path.dart';

enum ProcessOutcome { exited, timedOut, cancelled, startFailed }

enum OutputChannel { stdout, stderr }

typedef OutputChunk = ({OutputChannel channel, String text});

final class ProcessRequest {
  ProcessRequest({
    required this.executable,
    required List<String> arguments,
    required this.workingDirectory,
    List<WindowsPath> dependencies = const [],
    this.timeout = const Duration(seconds: 10),
    this.outputLimit = 64 * 1024,
  }) : arguments = List.unmodifiable(arguments),
       dependencies = List.unmodifiable(dependencies) {
    if (!executable.value.toLowerCase().endsWith('.exe') ||
        timeout <= Duration.zero ||
        outputLimit < 0 ||
        arguments.any((argument) => argument.contains('\x00')) ||
        arguments.fold<int>(
              executable.value.length,
              (length, arg) => length + 3 + 2 * arg.length,
            ) >=
            32767) {
      throw const FormatException('Parâmetros de processo inválidos.');
    }
    WindowsPath.parse(executable.value, localOnly: true);
    WindowsPath.parse(workingDirectory.value, localOnly: true);
    for (final dependency in dependencies) {
      WindowsPath.parse(dependency.value, localOnly: true);
    }
  }

  final WindowsPath executable;
  final List<String> arguments;
  final WindowsPath workingDirectory;
  final List<WindowsPath> dependencies;
  final Duration timeout;
  final int outputLimit;
}

final class ProcessCancellation {
  bool _cancelled = false;
  final _listeners = <void Function()>{};
  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final listeners = List.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      listener();
    }
  }

  void Function() listen(void Function() callback) {
    if (_cancelled) {
      callback();
      return () {};
    }
    _listeners.add(callback);
    return () => _listeners.remove(callback);
  }
}

final class ProcessReport {
  const ProcessReport(
    this.outcome, {
    this.exitCode,
    this.systemError,
    this.stdout = '',
    this.stderr = '',
    this.truncated = false,
  });
  final ProcessOutcome outcome;
  final int? exitCode;
  final int? systemError;

  /// Dados do subprocesso para consumo privado. Os registros usam [diagnostic].
  final String stdout;
  final String stderr;
  final bool truncated;

  Map<String, Object?> get diagnostic => {
    'outcome': outcome.name,
    'exitCode': exitCode,
    'systemError': systemError,
    'truncated': truncated,
  };

  @override
  String toString() => diagnostic.toString();
}

abstract interface class ProcessRunner {
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  });
}
