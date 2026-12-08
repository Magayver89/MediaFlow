import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  stdout.encoding = utf8;
  stderr.encoding = utf8;
  switch (args.first) {
    case 'echo':
      stdout.writeln(jsonEncode(args.skip(1).toList()));
      stderr.writeln('Erro de teste: ação em São Paulo');
    case 'volume':
      for (var i = 0; i < 768; i++) {
        stdout.writeln('ú' * 512);
        stderr.writeln('é' * 512);
        await Future.wait([stdout.flush(), stderr.flush()]);
      }
    case 'exit':
      stderr.writeln('erro controlado');
      exitCode = int.parse(args[1]);
    case 'sleep':
      await Future<void>.delayed(const Duration(minutes: 2));
    case 'tree' || 'tree-exit':
      final child = await Process.start(
        Platform.resolvedExecutable,
        [Platform.script.toFilePath(), 'sleep'],
        runInShell: false,
        mode: ProcessStartMode.detached,
      );
      stdout.writeln(child.pid);
      await stdout.flush();
      if (args.first == 'tree') {
        await Future<void>.delayed(const Duration(minutes: 2));
      } else {
        final exitSignal = File(args[1]);
        while (!exitSignal.existsSync()) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
    case 'timeout-tree':
      final child = await Process.start(Platform.resolvedExecutable, [
        Platform.script.toFilePath(),
        'tree',
      ], runInShell: false);
      unawaited(child.stderr.drain<void>());
      final grandchild = await child.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      stdout.writeln(jsonEncode([pid, child.pid, int.parse(grandchild)]));
      await stdout.flush();
      await Future<void>.delayed(const Duration(minutes: 2));
    case 'owner':
      final host = await Process.start(args[1], [
        pid.toString(),
        Directory.current.path,
        Platform.resolvedExecutable,
        Platform.script.toFilePath(),
        'tree',
      ], runInShell: false);
      unawaited(host.stderr.drain<void>());
      var skip = 5;
      final child = StringBuffer();
      await for (final bytes in host.stdout) {
        final header = skip.clamp(0, bytes.length);
        skip -= header;
        child.write(utf8.decode(bytes.sublist(header)));
        if (child.toString().contains('\n')) {
          stdout.writeln(
            jsonEncode([host.pid, int.parse(child.toString().trim())]),
          );
          await stdout.flush();
          await Future<void>.delayed(const Duration(minutes: 2));
          break;
        }
      }
    default:
      exitCode = 64;
  }
}
