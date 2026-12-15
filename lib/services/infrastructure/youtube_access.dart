import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/execution/execution.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../execution/windows_publication.dart';
import '../process/process_runner.dart';

final class YoutubeAccess {
  const YoutubeAccess(
    this.repository,
    this.vault,
    this.firefoxProfiles, {
    this.privateRoot,
  });

  final AccessRepository repository;
  final ReferenceVault vault;
  final WindowsPath? firefoxProfiles;
  final WindowsPath? privateRoot;
  static const maxCookieBytes = 512 * 1024;

  Future<bool> get firefoxAvailable async =>
      firefoxProfiles != null &&
      await Directory(firefoxProfiles!.value).exists();

  Future<void> save(AccessMode mode, String? selectedPath) async {
    if (mode == AccessMode.anonymous) {
      await repository.save(mode, null);
      await recoverPrivateStaging();
      return;
    }
    final path = _path(selectedPath, mode);
    final reference = <String, String>{'path': path.value};
    if (mode == AccessMode.firefox) {
      return _withFirefoxProfile(path, (identity) {
        reference['profileIdentity'] = identity;
        return repository.save(mode, vault.protect(jsonEncode(reference)));
      });
    }
    final source = await _cookieFile(path);
    reference['sha256'] = sha256.convert(source).toString();
    await repository.save(mode, vault.protect(jsonEncode(reference)));
  }

  Future<AccessSession> session({int? batch}) async {
    final configured = await repository.load(batch: batch);
    if (configured.mode == AccessMode.anonymous) {
      return AccessSession._(
        configured.mode,
        configured.revision,
        null,
        null,
        this,
      );
    }
    final Map<String, dynamic> reference;
    try {
      reference =
          jsonDecode(vault.reveal(configured.sealedReference!))
              as Map<String, dynamic>;
    } on AccessFailure {
      rethrow;
    } catch (_) {
      throw const AccessFailure(AccessProblem.protectedReference);
    }
    final mode = configured.mode;
    final identity = reference['profileIdentity'];
    if (mode == AccessMode.firefox &&
        (identity is! String ||
            !RegExp(r'^file-id:[0-9a-f]{48}$').hasMatch(identity))) {
      throw const AccessFailure(AccessProblem.changed);
    }
    return AccessSession._(
      mode,
      configured.revision,
      _path(reference['path'], mode),
      reference['sha256'] as String?,
      this,
      mode == AccessMode.firefox ? identity as String : null,
    );
  }

  /// Chamado com a exclusividade do perfil. A tabela contém apenas nomes
  /// gerados pelo aplicativo e identidades NTFS, nunca conteúdo do arquivo.
  Future<void> recoverPrivateStaging() async {
    final root = privateRoot;
    final registry = repository;
    if (root == null || registry is! AccessStagingRepository) return;
    final staging = registry as AccessStagingRepository;
    for (final item in await staging.privateStaging()) {
      if (!RegExp(r'^session-[A-Za-z0-9]{4,20}$').hasMatch(item.folder)) {
        continue;
      }
      final path = WindowsPath.parse(
        p.windows.join(root.value, item.folder),
        localOnly: true,
      );
      try {
        await withPinnedUpdateDirectory(root, (_) async {
          final type = await FileSystemEntity.type(
            path.value,
            followLinks: false,
          );
          if (type == FileSystemEntityType.notFound) {
            await staging.forgetStaging(item);
            return;
          }
          if (type != FileSystemEntityType.directory) return;
          final removed = await withPinnedUpdateDirectory(
            path,
            (directory) async =>
                directory.physicalKey == item.folderIdentity &&
                removeRegisteredLocalFile(
                  directory.file('session.txt'),
                  item.fileIdentity,
                ),
          );
          if (removed) {
            removeRegisteredEmptyDirectory(path, item.folderIdentity);
            await staging.forgetStaging(item);
          }
        });
      } catch (_) {
        // Identidade ou disponibilidade inconclusiva mantém o registro para revisão.
      }
    }
  }

  static WindowsPath _path(Object? value, AccessMode mode) {
    try {
      return WindowsPath.parse(value as String, localOnly: true);
    } catch (_) {
      throw AccessFailure(
        mode == AccessMode.firefox
            ? AccessProblem.unavailableProfile
            : AccessProblem.unavailableFile,
      );
    }
  }

  Future<void> _plain(
    FileSystemEntity item,
    WindowsPath path,
    AccessProblem problem,
  ) async {
    try {
      final resolved = (await item.resolveSymbolicLinks()).replaceFirst(
        r'\\?\',
        '',
      );
      if (WindowsPath.parse(resolved, localOnly: true).identity !=
          path.identity) {
        throw AccessFailure(problem);
      }
    } on FileSystemException catch (error) {
      throw AccessFailure(
        error.osError?.errorCode == 5 ? AccessProblem.permission : problem,
      );
    } on FormatException {
      throw AccessFailure(problem);
    }
  }

  Future<T> _withFirefoxProfile<T>(
    WindowsPath profile,
    Future<T> Function(String identity) action, {
    String? expectedIdentity,
  }) async {
    final problem = expectedIdentity == null
        ? AccessProblem.unavailableProfile
        : AccessProblem.changed;
    final root = firefoxProfiles;
    if (root == null || p.windows.dirname(profile.identity) != root.identity) {
      throw AccessFailure(problem);
    }
    var verified = false;
    try {
      return await withPinnedUpdateDirectory(profile, (pinned) async {
        final identity = pinned.physicalKey;
        if (expectedIdentity != null && identity != expectedIdentity) {
          throw AccessFailure(problem);
        }
        // O Firefox pode atualizar normalmente o arquivo e o WAL. A
        // autorização vincula a pasta, mantida aberta até o motor terminar.
        final database = pinned.file('cookies.sqlite');
        if (await FileSystemEntity.type(database.value, followLinks: false) !=
            FileSystemEntityType.file) {
          throw AccessFailure(problem);
        }
        await _plain(File(database.value), database, problem);
        verified = true;
        return action(identity);
      });
    } on ExecutionFailure {
      if (verified) rethrow;
      throw AccessFailure(problem);
    } on FileSystemException {
      if (verified) rethrow;
      throw AccessFailure(problem);
    }
  }

  Future<List<int>> _cookieFile(WindowsPath path) async {
    const problem = AccessProblem.unavailableFile;
    final file = File(path.value);
    if (p.windows.extension(path.value).toLowerCase() != '.txt') {
      throw const AccessFailure(AccessProblem.invalidFile);
    }
    await _plain(file, path, problem);
    try {
      final stream = await file.open();
      try {
        final length = await stream.length();
        if (length <= 0 || length > maxCookieBytes) {
          throw const AccessFailure(AccessProblem.invalidFile);
        }
        final bytes = await stream.read(length);
        if (bytes.length != length || (await stream.readByte()) != -1) {
          throw const AccessFailure(AccessProblem.changed);
        }
        await _plain(file, path, problem);
        cookieJarForYouTube(bytes);
        return bytes;
      } finally {
        await stream.close();
      }
    } on FileSystemException catch (error) {
      throw AccessFailure(
        error.osError?.errorCode == 5 ? AccessProblem.permission : problem,
      );
    }
  }
}

// O formato é validado em memória. O arquivo temporário contém somente as
// entradas cuja origem pertence ao serviço solicitado.
String cookieJarForYouTube(List<int> bytes) {
  const failure = AccessFailure(AccessProblem.invalidFile);
  try {
    final lines = const LineSplitter().convert(utf8.decode(bytes));
    if (lines.isEmpty ||
        !{
          '# Netscape HTTP Cookie File',
          '# HTTP Cookie File',
        }.contains(lines.first)) {
      throw failure;
    }
    final selected = <String>[];
    for (final line in lines.skip(1)) {
      if (line.isEmpty ||
          (line.startsWith('#') && !line.startsWith('#HttpOnly_'))) {
        continue;
      }
      final columns = line.split('\t');
      if (columns.length != 7 ||
          RegExp(r'[\x00-\x08\x0a-\x1f\x7f]').hasMatch(line) ||
          !{'TRUE', 'FALSE'}.contains(columns[1]) ||
          !columns[2].startsWith('/') ||
          !{'TRUE', 'FALSE'}.contains(columns[3]) ||
          int.tryParse(columns[4]) == null ||
          columns[5].isEmpty) {
        throw failure;
      }
      final domain = columns.first
          .replaceFirst(RegExp(r'^(?:#HttpOnly_)?\.?'), '')
          .toLowerCase();
      if (domain == 'youtube.com' || domain.endsWith('.youtube.com')) {
        selected.add(line);
      }
    }
    if (selected.isEmpty) throw failure;
    return ['# Netscape HTTP Cookie File', ...selected, ''].join('\n');
  } on FormatException {
    throw failure;
  }
}

final class AccessSession {
  const AccessSession._(
    this.mode,
    this.revision,
    this._path,
    this._digest,
    this._service, [
    this._firefoxIdentity,
  ]);
  final AccessMode mode;
  final int revision;
  final WindowsPath? _path;
  final String? _digest;
  final String? _firefoxIdentity;
  final YoutubeAccess _service;

  bool get authenticated => mode != AccessMode.anonymous;

  Future<void> verify() async {
    if ((await _service.repository.load()).revision != revision) {
      throw const AccessFailure(AccessProblem.changed);
    }
    if (mode == AccessMode.firefox) await _withAuthorizedFirefox(() async {});
    if (mode == AccessMode.cookieFile &&
        sha256.convert(await _service._cookieFile(_path!)).toString() !=
            _digest) {
      throw const AccessFailure(AccessProblem.changed);
    }
  }

  Future<ProcessReport> run(
    ProcessRunner runner,
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    if ((await _service.repository.load()).revision != revision) {
      throw const AccessFailure(AccessProblem.changed);
    }
    if (!authenticated) {
      return runner.run(
        request,
        cancellation: cancellation,
        onOutput: onOutput,
      );
    }
    if (cancellation?.isCancelled == true) {
      return const ProcessReport(ProcessOutcome.cancelled);
    }
    Future<ProcessReport> invoke(List<String> flags) => runner.run(
      ProcessRequest(
        executable: request.executable,
        workingDirectory: request.workingDirectory,
        dependencies: request.dependencies,
        timeout: request.timeout,
        outputLimit: request.outputLimit,
        arguments: [...flags, ...request.arguments],
      ),
      cancellation: cancellation,
      onOutput: onOutput,
    );
    final path = _path!;
    if (mode == AccessMode.firefox) {
      return _withAuthorizedFirefox(
        () => invoke([
          '--no-cookies',
          '--cookies-from-browser',
          'firefox:${path.value}',
        ]),
      );
    }
    final bytes = await _service._cookieFile(path);
    if (sha256.convert(bytes).toString() != _digest) {
      throw const AccessFailure(AccessProblem.changed);
    }
    final root = _service.privateRoot;
    final repository = _service.repository;
    if (root == null || repository is! AccessStagingRepository) {
      throw const AccessFailure(AccessProblem.permission);
    }
    final registry = repository as AccessStagingRepository;
    return withPinnedUpdateDirectory(root, (base) async {
      final folder = await Directory(base.path.value).createTemp('session-');
      final stage = WindowsPath.parse(folder.path, localOnly: true);
      AccessStaging? registered;
      var removed = false;
      try {
        return await withPinnedUpdateDirectory(stage, (directory) async {
          final jar = directory.file('session.txt');
          try {
            await writeNewLocalFile(
              jar,
              Stream.value(utf8.encode(cookieJarForYouTube(bytes))),
              register: (identity) async {
                final row = (
                  folder: p.windows.basename(stage.value),
                  folderIdentity: directory.physicalKey,
                  fileIdentity: identity,
                );
                await registry.registerStaging(row);
                registered = row;
              },
            );
            return await invoke([
              '--no-cookies-from-browser',
              '--cookies',
              jar.value,
            ]);
          } finally {
            if (registered case final row?) {
              removed = removeRegisteredLocalFile(jar, row.fileIdentity);
            }
          }
        });
      } finally {
        if ((removed, registered) case (true, final AccessStaging row)) {
          removeRegisteredEmptyDirectory(stage, row.folderIdentity);
          await registry.forgetStaging(row);
        }
      }
    }, create: true);
  }

  Future<T> _withAuthorizedFirefox<T>(Future<T> Function() action) =>
      _service._withFirefoxProfile(
        _path!,
        (_) => action(),
        expectedIdentity: _firefoxIdentity!,
      );
}
