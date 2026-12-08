import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import 'process_runner.dart';

final class WindowsProcessRunner implements ProcessRunner {
  WindowsProcessRunner({WindowsPath? launcher})
    : _launcher =
          launcher ??
          WindowsPath.parse(
            p.windows.join(
              p.windows.dirname(Platform.resolvedExecutable),
              'MediaFlowProcessHost.exe',
            ),
            localOnly: true,
          );

  final WindowsPath _launcher;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    Process? child;
    ProcessOutcome? stopped;
    var exited = false;
    void stop(ProcessOutcome reason) {
      if (exited || stopped != null) return;
      stopped = reason;
      child?.kill();
    }

    final unsubscribe = cancellation?.listen(
      () => stop(ProcessOutcome.cancelled),
    );
    final timer = Timer(request.timeout, () => stop(ProcessOutcome.timedOut));
    try {
      if (stopped != null) return ProcessReport(stopped!);
      final process = await Process.start(
        _launcher.value,
        [
          pid.toString(),
          request.workingDirectory.value,
          request.executable.value,
          ...request.arguments,
        ],
        workingDirectory: p.windows.dirname(_launcher.value),
        environment: {
          'PYTHONIOENCODING': 'utf-8',
          'PYTHONUTF8': '1',
          'DENO_NO_UPDATE_CHECK': '1',
        },
        runInShell: false,
      );
      child = process;
      if (stopped != null) process.kill();
      unawaited(process.stdin.close().catchError((Object _) {}));
      final out = _Capture(
        request.outputLimit,
        OutputChannel.stdout,
        onOutput,
        readsHeader: true,
      );
      final err = _Capture(request.outputLimit, OutputChannel.stderr, onOutput);
      final results = await Future.wait([
        process.exitCode.then((value) {
          exited = true;
          timer.cancel();
          return value;
        }),
        out.read(process.stdout),
        err.read(process.stderr),
      ]);
      final header = out.header;
      final launched = header.length == 5 && header[0] == 1;
      return ProcessReport(
        stopped ??
            (launched ? ProcessOutcome.exited : ProcessOutcome.startFailed),
        exitCode: launched && stopped == null ? results[0] as int : null,
        systemError: !launched && header.length == 5
            ? ByteData.sublistView(header).getUint32(1, Endian.little)
            : null,
        stdout: out.text,
        stderr: err.text,
        truncated: out.truncated || err.truncated,
      );
    } on ProcessException catch (error) {
      return ProcessReport(
        stopped ?? ProcessOutcome.startFailed,
        systemError: error.errorCode,
      );
    } on FileSystemException catch (error) {
      return ProcessReport(
        stopped ?? ProcessOutcome.startFailed,
        systemError: error.osError?.errorCode,
      );
    } finally {
      if (!exited) child?.kill();
      timer.cancel();
      unsubscribe?.call();
    }
  }
}

final class _Capture {
  _Capture(this.limit, this.channel, this.emit, {this.readsHeader = false});
  final int limit;
  final OutputChannel channel;
  final void Function(OutputChunk)? emit;
  final bool readsHeader;
  final _header = <int>[];
  final _bytes = BytesBuilder(copy: false);
  bool truncated = false;

  Uint8List get header => Uint8List.fromList(_header);
  String get text => utf8.decode(_bytes.takeBytes(), allowMalformed: true);

  Future<void> read(Stream<List<int>> stream) async {
    final sink = emit == null
        ? null
        : const Utf8Decoder(allowMalformed: true).startChunkedConversion(
            _TextSink((text) {
              try {
                emit!((channel: channel, text: text));
              } catch (_) {
                // Um consumidor de saída não pode interromper a drenagem do pipe.
              }
            }),
          );
    try {
      await for (var chunk in stream) {
        if (readsHeader && _header.length < 5) {
          final headerBytes = (5 - _header.length).clamp(0, chunk.length);
          _header.addAll(chunk.take(headerBytes));
          chunk = chunk.sublist(headerBytes);
        }
        if (chunk.isEmpty) continue;
        final keep = (limit - _bytes.length).clamp(0, chunk.length);
        _bytes.add(chunk.sublist(0, keep));
        truncated |= keep != chunk.length;
        sink?.add(chunk);
      }
    } finally {
      sink?.close();
    }
  }
}

final class _TextSink implements Sink<String> {
  _TextSink(this.output);
  final void Function(String) output;
  @override
  void add(String data) => output(data);
  @override
  void close() {}
}
