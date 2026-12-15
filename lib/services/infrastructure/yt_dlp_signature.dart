import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../engines/windows_engine_files.dart';
import '../execution/windows_publication.dart';
import '../process/process_runner.dart';
import 'official_releases.dart';

Future<void> verifyYtDlpSignature(
  ReleaseSource source,
  OfficialRelease release,
  UpdateDirectory directory,
  ProcessRunner runner,
  ProcessCancellation signal, {
  Future<void> Function(String name, String identity)? register,
}) async {
  const mismatch = UpdateFailure(UpdateProblem.signature);
  const fingerprint = 'AC0CBBE6848D6A873464AF4E57CF65933B5A7581';
  const keyDigest =
      '45d6b415928b5f3e228b461fa9e6d7eb56a824931c785ece00279a06c7a6d6e5';
  final programFiles = Platform.environment['ProgramFiles'];
  if (programFiles == null) throw mismatch;
  final git = WindowsPath.parse(
    p.windows.join(programFiles, 'Git', 'usr', 'bin', 'gpgv.exe'),
    localOnly: true,
  );
  final gpg = (await const WindowsEngineFiles().inspect(
    git,
    trustedDirectory: WindowsPath.parse(
      p.windows.dirname(git.value),
      localOnly: true,
    ),
  )).executable;
  if (gpg == null || gpg.identity != git.identity) throw mismatch;

  final armor = await source.ytDlpSignatureFile(release, 'public.key', signal);
  if (sha256.convert(armor).toString() != keyDigest) throw mismatch;
  final sums = await source.ytDlpSignatureFile(release, 'SHA2-256SUMS', signal);
  final signed = await source.ytDlpSignatureFile(
    release,
    'SHA2-256SUMS.sig',
    signal,
  );
  final match = const LineSplitter()
      .convert(utf8.decode(sums))
      .map(RegExp(r'^([a-f0-9]{64}) [ *]yt-dlp\.exe$').firstMatch)
      .nonNulls
      .singleOrNull;
  if (match?[1] != release.sha256) throw mismatch;
  final packet = base64.decode(
    const LineSplitter()
        .convert(ascii.decode(armor))
        .where(
          (line) => RegExp(r'^[A-Za-z0-9+/][A-Za-z0-9+/=]+$').hasMatch(line),
        )
        .join(),
  );
  final registered = <String, String>{};
  final files = {
    'upstream.gpg': packet,
    'checksums.txt': sums,
    'checksums.sig': signed,
  };
  String msys(String path) =>
      '/${path[0].toLowerCase()}${path.substring(2).replaceAll(r'\', '/')}';
  final names = files.keys.toList();
  Future<ProcessReport> verify(int index) {
    if (index < names.length) {
      final name = names[index];
      return directory.withFile(name, (stamp) {
        if (stamp.physicalKey != registered[name] ||
            stamp.sha256 != sha256.convert(files[name]!).toString()) {
          throw mismatch;
        }
        return verify(index + 1);
      });
    }
    return runner.run(
      ProcessRequest(
        executable: gpg,
        workingDirectory: directory.path,
        arguments: [
          '--homedir',
          msys(directory.path.value),
          '--keyring',
          msys(directory.file('upstream.gpg').value),
          '--status-fd',
          '1',
          msys(directory.file('checksums.sig').value),
          msys(directory.file('checksums.txt').value),
        ],
      ),
      cancellation: signal,
    );
  }

  final ProcessReport result;
  try {
    for (final entry in files.entries) {
      registered[entry.key] = await writeNewLocalFile(
        directory.file(entry.key),
        Stream.value(entry.value),
        register: register == null
            ? null
            : (identity) => register(entry.key, identity),
      );
    }
    result = await verify(0);
  } finally {
    for (final entry in registered.entries) {
      removeRegisteredLocalFile(directory.file(entry.key), entry.value);
    }
  }
  if (signal.isCancelled) throw const UpdateFailure(UpdateProblem.cancelled);
  if (result.outcome != ProcessOutcome.exited ||
      result.exitCode != 0 ||
      !result.stdout
          .split('\n')
          .any((line) => line.startsWith('[GNUPG:] VALIDSIG $fingerprint '))) {
    throw mismatch;
  }
}
