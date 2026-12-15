import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/native_output.dart';
import '../../domain/execution/execution.dart';
import '../../domain/persistence/download_library.dart';
import '../catalog/windows_planning_paths.dart';
import '../process/process_runner.dart';

enum PublicationCheckpoint {
  intentPersisted,
  previousMoved,
  filePublished,
  databaseCommitted,
}

/// Inspeciona o arquivo local e mantém sua identidade e conteúdo protegidos
/// até encaminhar a abertura ao Windows. Nenhum comando ou URL é interpretado.
Future<LibraryFileState> inspectLibraryFile(
  LibraryFile file, {
  bool open = false,
  bool folder = false,
}) async {
  if (file.superseded) return LibraryFileState.replaced;
  if (!Platform.isWindows) return LibraryFileState.unknown;
  final presence = inspectPublishedPresence(
    file.path,
    file.physicalKey,
    (state) => state,
  );
  if (presence != LibraryFileState.available) return presence;
  final directories = <int>[];
  int? handle;
  try {
    final path = WindowsPath.parse(file.path, localOnly: true).value;
    final parent = p.windows.dirname(path);
    if (!libraryMediaExtensions.contains(file.format) ||
        p.windows.extension(path).toLowerCase() != '.${file.format}') {
      return LibraryFileState.unknown;
    }
    final parts = p.windows.split(parent);
    var current = parts.first;
    if (!_localNtfs(current)) return LibraryFileState.unknown;
    directories.add(_pinDirectory(current));
    for (final component in parts.skip(1)) {
      current = p.windows.join(current, component);
      if (await FileSystemEntity.type(current, followLinks: false) ==
          FileSystemEntityType.notFound) {
        return LibraryFileState.missing;
      }
      directories.add(_pinDirectory(current));
    }
    handle = _openRegular(path, optional: true, deletable: false);
    if (handle == null) return LibraryFileState.missing;
    if (file.sha256 == null || file.physicalKey == null) {
      return LibraryFileState.unknown;
    }
    if (using((arena) => _physicalKey(handle!, arena)) != file.physicalKey) {
      return LibraryFileState.replaced;
    }
    final actual = await _stamp(handle, path);
    if (actual.bytes != file.bytes || actual.sha256 != file.sha256) {
      return LibraryFileState.changed;
    }
    if (open && !_openWithWindows(folder ? parent : path)) {
      throw const ExecutionFailure(ExecutionIssue.start);
    }
    return LibraryFileState.available;
  } on ExecutionFailure catch (error) {
    if (open && error.issue == ExecutionIssue.start) rethrow;
    return LibraryFileState.unknown;
  } on FormatException {
    return LibraryFileState.unknown;
  } on FileSystemException {
    return LibraryFileState.unknown;
  } finally {
    if (handle != null) _close(handle);
    for (final directory in directories.reversed) {
      _close(directory);
    }
  }
}

/// Verifica presença sem ler o conteúdo. Mantém os ancestrais abertos durante
/// o registro de ausência. A atestação fornece o identificador do volume.
T inspectPublishedPresence<T>(
  String value,
  String? expected,
  T Function(LibraryFileState) accept,
) {
  if (!Platform.isWindows ||
      expected == null ||
      !RegExp(r'^file-id:[0-9a-f]{48}$').hasMatch(expected)) {
    return accept(LibraryFileState.unknown);
  }
  final handles = <int>[];
  LibraryFileState observe() {
    final path = WindowsPath.parse(value, localOnly: true);
    final parts = p.windows.split(path.value);
    var current = parts.first;
    if (!_localNtfs(current)) return LibraryFileState.unavailable;
    final root = _pinDirectory(current);
    handles.add(root);
    final physical = using((arena) => _physicalKey(root, arena));
    if (physical.substring(0, 24) != expected.substring(0, 24)) {
      return LibraryFileState.unavailable;
    }
    for (final part in parts.skip(1).take(parts.length - 2)) {
      current = p.windows.join(current, part);
      handles.add(_pinDirectory(current));
    }
    return using((arena) {
      final handle = _openRegular(
        path.value,
        optional: true,
        deletable: false,
        singleLink: false,
      );
      if (handle == null) return LibraryFileState.missing;
      handles.add(handle);
      return _physicalKey(handle, arena) == expected
          ? LibraryFileState.available
          : LibraryFileState.replaced;
    });
  }

  try {
    LibraryFileState state;
    try {
      state = observe();
    } on FormatException {
      state = LibraryFileState.unknown;
    } on ExecutionFailure catch (error) {
      state = switch (error.detail) {
        'Windows 2' ||
        'Windows 3' when handles.isNotEmpty => LibraryFileState.missing,
        'Windows 5' => LibraryFileState.permissionDenied,
        'Windows 21' ||
        'Windows 1117' ||
        'Windows 1167' => LibraryFileState.unavailable,
        _ => LibraryFileState.unknown,
      };
    }
    return accept(state);
  } finally {
    for (final handle in handles.reversed) {
      _close(handle);
    }
  }
}

final _shellExecute = ffi.DynamicLibrary.open('shell32.dll')
    .lookupFunction<
      ffi.IntPtr Function(
        ffi.IntPtr,
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        ffi.Int32,
      ),
      int Function(
        int,
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        int,
      )
    >('ShellExecuteW');

bool _openWithWindows(String target) => using(
  (arena) =>
      _shellExecute(
        0,
        'open'.toNativeUtf16(allocator: arena),
        target.toNativeUtf16(allocator: arena),
        ffi.nullptr,
        ffi.nullptr,
        1,
      ) >
      32,
);

/// Publica somente em NTFS local. Os handles de diretório permanecem abertos
/// sem FILE_SHARE_DELETE e o rename resolve o nome por handle, sem sobrescrever.
final class WindowsPublication {
  const WindowsPublication({this.onCheckpoint});

  final Future<void> Function(PublicationCheckpoint)? onCheckpoint;

  Future<void> reconcile(
    PublicationRecovery recovery, {
    required Future<bool> Function(WindowsPath, MediaExpectation) validate,
    required Future<void> Function() confirm,
    required Future<void> Function() reopen,
  }) async {
    final handles = <int>[];
    int? open(String file, {bool deletable = false}) {
      final handle = _openRegular(file, optional: true, deletable: deletable);
      if (handle != null) handles.add(handle);
      return handle;
    }

    try {
      final plan = recovery.plan;
      final intent = recovery.intent;
      final directory = WindowsPath.parse(
        plan.directory.value,
        localOnly: true,
      );
      final staging = WindowsPath.parse(recovery.stagePath, localOnly: true);
      final target = WindowsPath.parse(intent.path.value, localOnly: true);
      if (p.windows.dirname(staging.value).toLowerCase() !=
              directory.identity ||
          p.windows.dirname(intent.staging.value).toLowerCase() !=
              staging.identity ||
          p.windows.dirname(target.value).toLowerCase() != directory.identity ||
          !RegExp(
            r'^\.mediaflow-[A-Za-z0-9]+$',
          ).hasMatch(p.windows.basename(staging.value))) {
        return;
      }
      final backupPath = p.windows.join(staging.value, 'anterior.backup');
      final previous = plan.replacement;
      if (intent.backup != (previous == null ? null : backupPath)) return;

      final parts = p.windows.split(directory.value);
      var current = parts.first;
      if (!_localNtfs(current)) return;
      handles.add(_pinDirectory(current));
      for (final part in parts.skip(1)) {
        current = p.windows.join(current, part);
        handles.add(_pinDirectory(current));
      }
      final parent = handles.last;
      final stage = _pinDirectory(staging.value);
      handles.add(stage);
      final pinned = List<int>.of(handles);
      bool directoriesRemainPlain() => using(
        (arena) => pinned.every(
          (handle) => (_attributes(handle, arena) & 0x410) == 0x10,
        ),
      );
      var resolved = await Directory(directory.value).resolveSymbolicLinks();
      if (resolved.startsWith(r'\\?\')) resolved = resolved.substring(4);
      if (WindowsPath.parse(resolved, localOnly: true).identity !=
              plan.directoryKey ||
          !directoriesRemainPlain()) {
        return;
      }
      if (using((arena) => _physicalKey(stage, arena)) !=
          recovery.stageIdentity) {
        return;
      }
      final targetHandle = open(target.value);
      final stagedHandle = open(intent.staging.value);
      final backupHandle = previous == null
          ? null
          : open(backupPath, deletable: true);
      final targetStamp = targetHandle == null
          ? null
          : await _stamp(targetHandle, target.value);
      final stagedStamp = stagedHandle == null
          ? null
          : await _stamp(stagedHandle, intent.staging.value);
      final backupStamp = backupHandle == null
          ? null
          : await _stamp(backupHandle, backupPath);
      if (targetStamp == intent.observation &&
          stagedStamp == null &&
          backupStamp == previous) {
        if (await validate(target, intent.media) && directoriesRemainPlain()) {
          await confirm();
        }
        return;
      }
      if (stagedStamp != intent.observation || !directoriesRemainPlain()) {
        return;
      }
      if (targetStamp == previous && backupStamp == null) {
        await reopen();
        return;
      }
      if (targetHandle == null &&
          backupHandle != null &&
          backupStamp == previous) {
        _rename(backupHandle, parent, p.windows.basename(target.value));
        await reopen();
      }
    } on FormatException {
      return;
    } on FileSystemException {
      return;
    } on ExecutionFailure {
      return;
    } finally {
      for (final handle in handles.reversed) {
        _close(handle);
      }
    }
  }

  Future<WindowsStage> createStage(ExecutionPlan plan) async {
    final locks = <int>[];
    try {
      final authorized = WindowsPath.parse(
        plan.directory.value,
        localOnly: true,
      );
      final parts = p.windows.split(authorized.value);
      final root = parts.first;
      if (using((arena) => _driveType(root.toNativeUtf16(allocator: arena))) <=
          1) {
        throw const ExecutionFailure(ExecutionIssue.storageUnavailable);
      }
      if (!_localNtfs(root)) {
        throw const ExecutionFailure(ExecutionIssue.unsupportedDestination);
      }
      var next = root;
      locks.add(_pinDirectory(next));
      for (var index = 1; index < parts.length; index++) {
        next = p.windows.join(next, parts[index]);
        if (index == parts.length - 1 &&
            plan.playlistId != null &&
            await FileSystemEntity.type(next, followLinks: false) ==
                FileSystemEntityType.notFound) {
          await Directory(next).create();
        }
        locks.add(_pinDirectory(next));
      }
      var resolved = await Directory(authorized.value).resolveSymbolicLinks();
      if (resolved.startsWith(r'\\?\')) resolved = resolved.substring(4);
      final physical = WindowsPath.parse(resolved, localOnly: true);
      if (physical.identity != plan.directoryKey ||
          p.windows.basename(plan.file.value).length > 255 ||
          plan.file.value.length > 259 ||
          p.windows.dirname(plan.file.value).toLowerCase() !=
              authorized.identity) {
        throw const ExecutionFailure(ExecutionIssue.changed);
      }
      final temporary = await Directory(
        authorized.value,
      ).createTemp('.mediaflow-');
      locks.add(_pinDirectory(temporary.path));
      return WindowsStage._(plan, temporary, locks, onCheckpoint);
    } catch (error) {
      for (final lock in locks.reversed) {
        _close(lock);
      }
      if (error is FormatException) {
        throw const ExecutionFailure(ExecutionIssue.unsupportedDestination);
      }
      rethrow;
    }
  }
}

/// Mantém os ancestrais do diretório de atualização presos ao volume local.
Future<T> withPinnedUpdateDirectory<T>(
  WindowsPath path,
  Future<T> Function(UpdateDirectory) action, {
  bool create = false,
}) async {
  final handles = <int>[];
  try {
    final parts = p.windows.split(path.value);
    var parent = parts.first;
    if (!_localNtfs(parent)) {
      throw const ExecutionFailure(ExecutionIssue.storageUnavailable);
    }
    handles.add(_pinDirectory(parent));
    for (var i = 1; i < parts.length; i++) {
      parent = p.windows.join(parent, parts[i]);
      if (create &&
          i == parts.length - 1 &&
          await FileSystemEntity.type(parent, followLinks: false) ==
              FileSystemEntityType.notFound) {
        await Directory(parent).create();
      }
      handles.add(_pinDirectory(parent));
    }
    return await action(UpdateDirectory._(path, handles.last));
  } finally {
    for (final handle in handles.reversed) {
      _close(handle);
    }
  }
}

final class UpdateDirectory {
  const UpdateDirectory._(this.path, this._handle);
  final WindowsPath path;
  final int _handle;

  String get physicalKey => using((arena) => _physicalKey(_handle, arena));

  WindowsPath file(String name) {
    if (safeWindowsName(name, explicit: true) != name) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    return WindowsPath.parse(p.windows.join(path.value, name), localOnly: true);
  }

  Future<T> withFile<T>(
    String name,
    Future<T> Function(ArtifactStamp) action,
  ) async {
    final value = file(name).value;
    final handle = _openRegular(value, deletable: false)!;
    try {
      return await action(await _stamp(handle, value));
    } finally {
      _close(handle);
    }
  }

  /// SQLite mantém seus próprios locks de leitura/escrita. Este handle impede
  /// a troca do arquivo sem bloquear as conexões SQLite sobre a mesma identidade.
  Future<T> withDatabaseFile<T>(
    String name,
    Future<T> Function(WindowsPath path, String identity) action,
  ) async {
    final value = file(name);
    final handle = _openRegular(
      value.value,
      deletable: false,
      databaseIdentity: true,
    )!;
    try {
      return await action(value, using((arena) => _physicalKey(handle, arena)));
    } finally {
      _close(handle);
    }
  }
}

Future<String> writeNewLocalFile(
  WindowsPath path,
  Stream<List<int>> content, {
  Future<void> Function(String)? register,
}) async {
  final file = NewLocalFile(path);
  try {
    final identity = file.identity;
    await register?.call(identity);
    await for (final chunk in content) {
      file.write(chunk);
    }
    file.flush();
    return identity;
  } finally {
    file.close();
  }
}

final class NewLocalFile {
  NewLocalFile(WindowsPath path)
    : _handle = using(
        (arena) => _open(
          path.value.toNativeUtf16(allocator: arena),
          _genericRead | _genericWrite,
          0,
          ffi.nullptr,
          _createNew,
          _noFollow,
          0,
        ),
      ) {
    if (_handle == -1) throw _winFailure(_lastError());
  }

  final int _handle;
  String get identity => using((arena) => _physicalKey(_handle, arena));

  void write(List<int> chunk) => using((arena) {
    if (chunk.isEmpty) return;
    final buffer = arena<ffi.Uint8>(chunk.length);
    final done = arena<ffi.Uint32>();
    buffer.asTypedList(chunk.length).setAll(0, chunk);
    if (_write(_handle, buffer, chunk.length, done, ffi.nullptr) == 0 ||
        done.value != chunk.length) {
      throw _winFailure(_lastError());
    }
  });

  void flush() {
    if (_flush(_handle) == 0) throw _winFailure(_lastError());
  }

  void close() => _close(_handle);
}

bool removeRegisteredLocalFile(WindowsPath path, String identity) {
  final handle = _openRegular(path.value, optional: true);
  if (handle == null) return true;
  try {
    return using((arena) {
      if (_physicalKey(handle, arena) != identity) return false;
      final disposition = arena<ffi.Uint8>()..value = 1;
      final status = _set(handle, arena<ffi.Uint64>(2), disposition, 1, 13);
      if (status != 0) throw _winFailure(_dosError(status));
      return true;
    });
  } finally {
    _close(handle);
  }
}

bool removeRegisteredEmptyDirectory(WindowsPath path, String identity) =>
    _removeMatchingEmptyDirectory(path.value, identity);

final class WindowsStage {
  WindowsStage._(this.plan, this.directory, this._locks, this._onCheckpoint);
  final ExecutionPlan plan;
  final Directory directory;
  final List<int> _locks;
  final Future<void> Function(PublicationCheckpoint)? _onCheckpoint;
  bool _closed = false;

  String get physicalKey => using((arena) => _physicalKey(_locks.last, arena));

  /// Encerra o staging e tenta removê-lo. Os ancestrais continuam protegidos
  /// durante a troca do handle e a identidade é reconfirmada no novo handle.
  bool removeEmpty(String expected) {
    if (_closed || expected != physicalKey) return false;
    _checkPinnedDirectories();
    _close(_locks.removeLast());
    try {
      return _removeMatchingEmptyDirectory(directory.path, expected);
    } finally {
      close();
    }
  }

  WindowsPath file(String name) {
    if (safeWindowsName(name, explicit: true) != name) {
      throw const ExecutionFailure(ExecutionIssue.conflict);
    }
    final path = WindowsPath.parse(
      p.windows.join(directory.path, name),
      localOnly: true,
    );
    if (path.value.length > 259) {
      throw const ExecutionFailure(ExecutionIssue.unsupportedDestination);
    }
    return path;
  }

  Future<void> checkCapacity(int estimate) async {
    final path = directory.path;
    final free = await Isolate.run(() => _space(path));
    if (free == null) throw const ExecutionFailure(ExecutionIssue.permission);
    if (free < estimate) throw const ExecutionFailure(ExecutionIssue.diskFull);
  }

  Future<void> checkTarget() async {
    final handle = _openTarget();
    if (handle == null) return;
    try {
      if (await _stamp(handle, plan.file.value) != plan.replacement) {
        throw const ExecutionFailure(ExecutionIssue.changed);
      }
    } finally {
      _close(handle);
    }
  }

  int? _openTarget() {
    final existing = _openRegular(plan.file.value, optional: true);
    if (existing == null && plan.replacement != null) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    if (existing != null && plan.replacement == null) {
      _close(existing);
      throw const ExecutionFailure(ExecutionIssue.conflict);
    }
    return existing;
  }

  /// Valida a versão lida pelo FFprobe sob lock e registra a intenção antes do
  /// primeiro rename. O callback de confirmação mantém os handles até o commit.
  Future<void> publish(
    WindowsPath staged,
    ArtifactStamp validated,
    MediaExpectation media, {
    required Future<void> Function(PublicationIntent) prepare,
    required Future<void> Function(PublicationIntent) complete,
  }) async {
    if (_closed ||
        p.windows.dirname(staged.value).toLowerCase() !=
            directory.path.toLowerCase()) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    final source = _openRegular(staged.value, writable: true)!;
    int? previous;
    var displaced = false;
    try {
      final original = await _stamp(source, staged.value);
      if (original != validated) {
        throw const ExecutionFailure(ExecutionIssue.changed);
      }
      if (_flush(source) == 0) throw _winFailure(_lastError());
      previous = _openTarget();
      if (previous != null &&
          await _stamp(previous, plan.file.value) != plan.replacement) {
        throw const ExecutionFailure(ExecutionIssue.changed);
      }
      final backup = previous == null ? null : file('anterior.backup').value;
      final intent = (
        staging: staged,
        path: plan.file,
        observation: original,
        media: media,
        backup: backup,
      );
      await prepare(intent);
      await _onCheckpoint?.call(PublicationCheckpoint.intentPersisted);
      _checkPinnedDirectories();
      final name = p.windows.basename(plan.file.value);
      if (previous != null) {
        _rename(previous, _locks.last, 'anterior.backup');
        displaced = true;
      }
      try {
        if (displaced) {
          await _onCheckpoint?.call(PublicationCheckpoint.previousMoved);
        }
        _checkPinnedDirectories();
        _rename(source, _locks[_locks.length - 2], name);
      } on ExecutionFailure {
        if (displaced) {
          try {
            _rename(previous!, _locks[_locks.length - 2], name);
            displaced = false;
          } on ExecutionFailure {
            throw const ExecutionFailure(ExecutionIssue.uncertain);
          }
        }
        rethrow;
      }
      try {
        await _onCheckpoint?.call(PublicationCheckpoint.filePublished);
        await complete(intent);
      } catch (_) {
        throw const ExecutionFailure(ExecutionIssue.database);
      }
      await _onCheckpoint?.call(PublicationCheckpoint.databaseCommitted);
    } finally {
      if (previous != null) _close(previous);
      _close(source);
    }
  }

  /// Copia para um arquivo independente enquanto a origem está aberta sem
  /// compartilhamento de escrita ou exclusão.
  Future<ArtifactStamp> copyVerified(
    WindowsPath source,
    ArtifactStamp expected,
    WindowsPath destination, {
    ProcessCancellation? cancellation,
    WindowsPath? priorStage,
    String? priorStageIdentity,
  }) async {
    _checkStaged(destination);
    final int? prior;
    if (priorStage != null) {
      if (p.windows.dirname(priorStage.value).toLowerCase() !=
              plan.directory.identity ||
          !RegExp(
            r'^\.mediaflow-[a-zA-Z0-9]+$',
          ).hasMatch(p.windows.basename(priorStage.value)) ||
          p.windows.dirname(source.value).toLowerCase() !=
              priorStage.identity) {
        throw const ExecutionFailure(ExecutionIssue.preservedSource);
      }
      prior = _pinDirectory(priorStage.value);
      if (priorStageIdentity != null &&
          using((arena) => _physicalKey(prior!, arena)) != priorStageIdentity) {
        _close(prior);
        throw const ExecutionFailure(ExecutionIssue.preservedSource);
      }
    } else {
      prior = null;
    }
    int? handle;
    int? event;
    void Function()? unlisten;
    try {
      final opened = _openRegular(
        source.value,
        optional: true,
        deletable: false,
        singleLink: priorStage != null,
      );
      if (opened == null) throw const ExecutionFailure(ExecutionIssue.reuse);
      handle = opened;
      if (cancellation != null) {
        final cancelEvent = _createEvent(ffi.nullptr, 1, 0, ffi.nullptr);
        if (cancelEvent == 0) throw _winFailure(_lastError());
        event = cancelEvent;
        unlisten = cancellation.listen(() => _setEvent(cancelEvent));
      }
      final observed = await _stamp(opened, source.value, cancelEvent: event);
      if (observed != expected) {
        throw const ExecutionFailure(ExecutionIssue.reuse);
      }
      final target = destination.value;
      final copyEvent = event;
      final physical = await Isolate.run(
        () => _copy(opened, target, copyEvent),
      );
      return await withVerifiedFile(destination, (copy) async {
        if (copy.physicalKey != physical ||
            copy.physicalKey == observed.physicalKey ||
            copy.bytes != observed.bytes ||
            copy.sha256 != observed.sha256) {
          throw const ExecutionFailure(ExecutionIssue.reuse);
        }
        return copy;
      }, cancelEvent: event);
    } finally {
      unlisten?.call();
      if (event != null) _close(event);
      if (handle != null) _close(handle);
      if (prior != null) _close(prior);
    }
  }

  Future<void> appendVerifiedTransfer(
    WindowsPath incomplete,
    WindowsPath target,
    ArtifactStamp? expected,
    Stream<List<int>> bytes,
    int length,
    ProcessCancellation signal,
    void Function(int, int) progress,
    void Function(ArtifactStamp) onInterrupted,
  ) async {
    _checkStaged(incomplete);
    _checkStaged(target);
    final handle = expected != null
        ? _openRegular(incomplete.value, writable: true)!
        : using(
            (arena) => _open(
              incomplete.value.toNativeUtf16(allocator: arena),
              _genericRead | _genericWrite | _delete,
              _shareRead,
              ffi.nullptr,
              _createNew,
              _noFollow,
              0,
            ),
          );
    if (handle == -1) throw _winFailure(_lastError());
    var written = 0;
    var positionVerified = false;
    try {
      if (expected != null &&
          await _stamp(handle, incomplete.value) != expected) {
        throw const ExecutionFailure(ExecutionIssue.changed);
      }
      if (_seek(handle, 0, ffi.nullptr, 2) == 0) {
        throw _winFailure(_lastError());
      }
      written = expected?.bytes ?? 0;
      positionVerified = true;
      await for (final chunk in bytes) {
        if (signal.isCancelled) {
          throw const ExecutionFailure(ExecutionIssue.cancelled);
        }
        if (chunk.isEmpty) continue;
        if (written + chunk.length > length) {
          throw const ExecutionFailure(ExecutionIssue.validation);
        }
        using((arena) {
          final buffer = arena<ffi.Uint8>(chunk.length);
          buffer.asTypedList(chunk.length).setAll(0, chunk);
          final count = arena<ffi.Uint32>();
          if (_write(handle, buffer, chunk.length, count, ffi.nullptr) == 0) {
            throw _winFailure(_lastError());
          }
          if (count.value != chunk.length) {
            throw const ExecutionFailure(ExecutionIssue.io);
          }
        });
        written += chunk.length;
        progress(written, length);
      }
      if (signal.isCancelled) {
        throw const ExecutionFailure(ExecutionIssue.cancelled);
      }
      if (written != length) {
        throw const ExecutionFailure(ExecutionIssue.interrupted);
      }
      if (_flush(handle) == 0) throw _winFailure(_lastError());
      _checkPinnedDirectories();
      _rename(handle, _locks.last, p.windows.basename(target.value));
    } catch (_) {
      if (positionVerified &&
          written > 0 &&
          written < length &&
          _flush(handle) != 0 &&
          _seek(handle, 0, ffi.nullptr, 0) != 0) {
        try {
          _checkPinnedDirectories();
          final stamp = await _stamp(handle, incomplete.value);
          if (stamp.bytes == written) onInterrupted(stamp);
        } on ExecutionFailure {
          // Sem prova do handle gravador, preserve o arquivo sem autorizar retomada.
        } on FileSystemException {
          // O caminho já não é observável. A falha original continua sendo reportada.
        }
      }
      rethrow;
    } finally {
      _close(handle);
    }
  }

  Future<T> withVerifiedFile<T>(
    WindowsPath file,
    Future<T> Function(ArtifactStamp) inspect, {
    ArtifactStamp? expected,
    int? cancelEvent,
  }) async {
    _checkStaged(file);
    final handle = _openRegular(file.value, deletable: false)!;
    try {
      final stamp = await _stamp(handle, file.value, cancelEvent: cancelEvent);
      if (expected != null && stamp != expected) {
        throw const ExecutionFailure(ExecutionIssue.changed);
      }
      return await inspect(stamp);
    } finally {
      _close(handle);
    }
  }

  void _checkStaged(WindowsPath file) {
    if (_closed ||
        p.windows.dirname(file.value).toLowerCase() !=
            directory.path.toLowerCase()) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    _checkPinnedDirectories();
  }

  void _checkPinnedDirectories() => using((arena) {
    for (final folder in _locks) {
      if ((_attributes(folder, arena) & 0x410) != 0x10) {
        throw const ExecutionFailure(ExecutionIssue.unsupportedDestination);
      }
    }
  });

  Future<void> removeOwned(WindowsPath file, ArtifactStamp expected) async {
    if (_closed ||
        p.windows.dirname(file.value).toLowerCase() !=
            directory.path.toLowerCase()) {
      return;
    }
    final handle = _openRegular(file.value, optional: true);
    if (handle == null) return;
    try {
      if (await _stamp(handle, file.value) != expected) return;
      using((arena) {
        final disposition = arena<ffi.Uint8>()..value = 1;
        final status = _set(handle, arena<ffi.Uint64>(2), disposition, 1, 13);
        if (status != 0) throw _winFailure(_dosError(status));
      });
    } finally {
      _close(handle);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final lock in _locks.reversed) {
      _close(lock);
    }
  }
}

final _kernel = ffi.DynamicLibrary.open('kernel32.dll');
final _createEvent = _kernel
    .lookupFunction<
      ffi.IntPtr Function(
        ffi.Pointer<ffi.Void>,
        ffi.Int32,
        ffi.Int32,
        ffi.Pointer<Utf16>,
      ),
      int Function(ffi.Pointer<ffi.Void>, int, int, ffi.Pointer<Utf16>)
    >('CreateEventW');
final _setEvent = _kernel
    .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
      'SetEvent',
    );
final _waitEvent = _kernel
    .lookupFunction<
      ffi.Uint32 Function(ffi.IntPtr, ffi.Uint32),
      int Function(int, int)
    >('WaitForSingleObject', isLeaf: true);
final _open = _kernel
    .lookupFunction<
      ffi.IntPtr Function(
        ffi.Pointer<Utf16>,
        ffi.Uint32,
        ffi.Uint32,
        ffi.Pointer<ffi.Void>,
        ffi.Uint32,
        ffi.Uint32,
        ffi.IntPtr,
      ),
      int Function(
        ffi.Pointer<Utf16>,
        int,
        int,
        ffi.Pointer<ffi.Void>,
        int,
        int,
        int,
      )
    >('CreateFileW');
final _lastError = _kernel
    .lookupFunction<ffi.Uint32 Function(), int Function()>('GetLastError');
final _close = _kernel
    .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
      'CloseHandle',
    );
final _flush = _kernel
    .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
      'FlushFileBuffers',
    );
final _get = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Int32,
        ffi.Pointer<ffi.Uint8>,
        ffi.Uint32,
      ),
      int Function(int, int, ffi.Pointer<ffi.Uint8>, int)
    >('GetFileInformationByHandleEx');
final _nt = ffi.DynamicLibrary.open('ntdll.dll');
final _set = _nt
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint8>,
        ffi.Uint32,
        ffi.Int32,
      ),
      int Function(
        int,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint8>,
        int,
        int,
      )
    >('NtSetInformationFile');
final _dosError = _nt
    .lookupFunction<ffi.Uint32 Function(ffi.Int32), int Function(int)>(
      'RtlNtStatusToDosError',
      isLeaf: true,
    );
final _read = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Pointer<ffi.Uint8>,
        ffi.Uint32,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Void>,
      ),
      int Function(
        int,
        ffi.Pointer<ffi.Uint8>,
        int,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Void>,
      )
    >('ReadFile');
final _write = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Pointer<ffi.Uint8>,
        ffi.Uint32,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Void>,
      ),
      int Function(
        int,
        ffi.Pointer<ffi.Uint8>,
        int,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Void>,
      )
    >('WriteFile');
final _seek = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Int64,
        ffi.Pointer<ffi.Int64>,
        ffi.Uint32,
      ),
      int Function(int, int, ffi.Pointer<ffi.Int64>, int)
    >('SetFilePointerEx');
final _driveType = _kernel
    .lookupFunction<
      ffi.Uint32 Function(ffi.Pointer<Utf16>),
      int Function(ffi.Pointer<Utf16>)
    >('GetDriveTypeW');
final _volume = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        ffi.Uint32,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<Utf16>,
        ffi.Uint32,
      ),
      int Function(
        ffi.Pointer<Utf16>,
        ffi.Pointer<Utf16>,
        int,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<ffi.Uint32>,
        ffi.Pointer<Utf16>,
        int,
      )
    >('GetVolumeInformationW');
final _free = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.Pointer<Utf16>,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
      ),
      int Function(
        ffi.Pointer<Utf16>,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
        ffi.Pointer<ffi.Uint64>,
      )
    >('GetDiskFreeSpaceExW');

bool _localNtfs(String root) => using((arena) {
  final native = root.toNativeUtf16(allocator: arena);
  if (_driveType(native) != 3) return false;
  final filesystem = arena<ffi.Uint16>(32).cast<Utf16>();
  return _volume(
            native,
            ffi.nullptr,
            0,
            ffi.nullptr,
            ffi.nullptr,
            ffi.nullptr,
            filesystem,
            32,
          ) !=
          0 &&
      filesystem.toDartString() == 'NTFS';
});

int? _space(String folder) => using((arena) {
  final size = arena<ffi.Uint64>();
  return _free(
            folder.toNativeUtf16(allocator: arena),
            size,
            ffi.nullptr,
            ffi.nullptr,
          ) ==
          0
      ? null
      : size.value;
});

const _noFollow = 0x00200000;
const _directory = 0x02000000;
const _delete = 0x00010000;
const _genericRead = 0x80000000;
const _genericWrite = 0x40000000;
const _readAttributes = 0x80;
const _traverse = 0x20;
const _openExisting = 3;
const _createNew = 1;
const _shareRead = 1;
const _shareWrite = 2;

int _pinDirectory(String path, {bool deletable = false}) => using((arena) {
  final handle = _open(
    path.toNativeUtf16(allocator: arena),
    _readAttributes | _traverse | (deletable ? _delete : 0),
    _shareRead | _shareWrite,
    ffi.nullptr,
    _openExisting,
    _directory | _noFollow,
    0,
  );
  if (handle == -1) throw _winFailure(_lastError());
  try {
    final attrs = _attributes(handle, arena);
    if ((attrs & 0x410) != 0x10) {
      throw const ExecutionFailure(ExecutionIssue.unsupportedDestination);
    }
    return handle;
  } catch (_) {
    _close(handle);
    rethrow;
  }
});

bool _deleteEmptyDirectory(int handle) => using((arena) {
  final disposition = arena<ffi.Uint8>()..value = 1;
  final status = _set(handle, arena<ffi.Uint64>(2), disposition, 1, 13);
  if (status == 0) return true;
  final error = _dosError(status);
  if (error == 145) return false;
  throw _winFailure(error);
});

/// A chamada requer a mesma exclusividade da execução. Nenhum nome é usado
/// para exclusão depois que a identidade do diretório foi confirmada.
bool removeRecordedEmptyStage(
  String directory,
  String destination,
  String expected,
) {
  final stage = WindowsPath.parse(directory, localOnly: true);
  final parent = WindowsPath.parse(destination, localOnly: true);
  if (p.windows.dirname(stage.value).toLowerCase() != parent.identity ||
      !RegExp(
        r'^\.mediaflow-[A-Za-z0-9]+$',
      ).hasMatch(p.windows.basename(stage.value))) {
    return false;
  }
  final parts = p.windows.split(parent.value);
  if (!_localNtfs(parts.first)) return false;
  final handles = <int>[];
  try {
    var path = parts.first;
    handles.add(_pinDirectory(path));
    for (final part in parts.skip(1)) {
      path = p.windows.join(path, part);
      handles.add(_pinDirectory(path));
    }
    return _removeMatchingEmptyDirectory(stage.value, expected);
  } finally {
    for (final handle in handles.reversed) {
      _close(handle);
    }
  }
}

bool _removeMatchingEmptyDirectory(String path, String expected) {
  final handle = _pinDirectory(path, deletable: true);
  try {
    return using((arena) => _physicalKey(handle, arena)) == expected &&
        _deleteEmptyDirectory(handle);
  } finally {
    _close(handle);
  }
}

int? _openRegular(
  String path, {
  bool optional = false,
  bool deletable = true,
  bool writable = false,
  bool singleLink = true,
  bool databaseIdentity = false,
}) => using((arena) {
  final handle = _open(
    path.toNativeUtf16(allocator: arena),
    databaseIdentity
        ? _genericRead
        : _genericRead |
              (deletable ? _delete : 0) |
              (writable ? _genericWrite : 0),
    databaseIdentity ? _shareRead | _shareWrite : _shareRead,
    ffi.nullptr,
    _openExisting,
    _noFollow,
    0,
  );
  if (handle == -1) {
    final error = _lastError();
    if (optional) {
      if ({2, 3}.contains(error)) return null;
      if (error == 0) {
        if (FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw _winFailure(error);
        }
        try {
          File(path).openSync().closeSync();
        } on FileSystemException catch (failure) {
          final code = failure.osError?.errorCode;
          if ({2, 3}.contains(code) &&
              FileSystemEntity.typeSync(path, followLinks: false) ==
                  FileSystemEntityType.notFound) {
            return null;
          }
          if (code != null) throw _winFailure(code);
        }
      }
    }
    throw _winFailure(error);
  }
  try {
    if ((_attributes(handle, arena) & 0x410) != 0) {
      throw const ExecutionFailure(ExecutionIssue.conflict);
    }
    if (singleLink) {
      final data = arena<ffi.Uint8>(24);
      if (_get(handle, 1, data, 24) == 0) throw _winFailure(_lastError());
      if (ByteData.sublistView(
            data.asTypedList(24),
          ).getUint32(16, Endian.little) !=
          1) {
        throw const ExecutionFailure(ExecutionIssue.conflict);
      }
    }
    return handle;
  } catch (_) {
    _close(handle);
    rethrow;
  }
});

int _attributes(int handle, Arena arena) {
  final data = arena<ffi.Uint8>(8);
  if (_get(handle, 9, data, 8) == 0) throw _winFailure(_lastError());
  return ByteData.sublistView(data.asTypedList(8)).getUint32(0, Endian.little);
}

void _rename(int handle, int root, String name) => using((arena) {
  if (safeWindowsName(name, explicit: true) != name) {
    throw const ExecutionFailure(ExecutionIssue.conflict);
  }
  // FILE_RENAME_INFO x64: flags em 0, HANDLE em 8, comprimento em 16.
  final size = 20 + (name.length + 1) * 2;
  final ptr = arena<ffi.Uint8>(size < 24 ? 24 : size);
  final data = ByteData.sublistView(ptr.asTypedList(size));
  data.setUint64(8, root, Endian.little);
  data.setUint32(16, name.length * 2, Endian.little);
  for (var offset = 0; offset < name.length; offset++) {
    data.setUint16(20 + offset * 2, name.codeUnitAt(offset), Endian.little);
  }
  final status = _set(handle, arena<ffi.Uint64>(2), ptr, size, 10);
  if (status != 0) throw _winFailure(_dosError(status));
});

Future<ArtifactStamp> _stamp(
  int handle,
  String path, {
  int? cancelEvent,
}) async {
  final observation = await Isolate.run(() => _readStamp(handle, cancelEvent));
  final stat = await File(path).stat();
  if (stat.type != FileSystemEntityType.file || stat.size != observation.$2) {
    throw const ExecutionFailure(ExecutionIssue.changed);
  }
  return (
    physicalKey: observation.$1,
    bytes: observation.$2,
    sha256: observation.$3,
    modifiedMicros: stat.modified.microsecondsSinceEpoch,
  );
}

String _physicalKey(int handle, Arena arena) {
  final native = arena<ffi.Uint8>(24);
  if (_get(handle, 18, native, 24) == 0) throw _winFailure(_lastError());
  return 'file-id:${native.asTypedList(24).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
}

(String, int, String) _readStamp(int handle, int? event) => using((arena) {
  final key = _physicalKey(handle, arena);
  final buffer = arena<ffi.Uint8>(65536);
  final count = arena<ffi.Uint32>();
  final recipient = _DigestResult();
  final digest = sha256.startChunkedConversion(recipient);
  var size = 0;
  while (true) {
    _checkCancellation(event);
    if (_read(handle, buffer, 65536, count, ffi.nullptr) == 0) {
      throw _winFailure(_lastError());
    }
    if (count.value == 0) break;
    size += count.value;
    digest.add(buffer.asTypedList(count.value));
  }
  digest.close();
  return (key, size, recipient.value.toString());
});

String _copy(int source, String destination, int? event) => using((arena) {
  _checkCancellation(event);
  if (_seek(source, 0, ffi.nullptr, 0) == 0) throw _winFailure(_lastError());
  final target = _open(
    destination.toNativeUtf16(allocator: arena),
    _genericWrite,
    0,
    ffi.nullptr,
    _createNew,
    _noFollow,
    0,
  );
  if (target == -1) throw _winFailure(_lastError());
  try {
    final bytes = arena<ffi.Uint8>(65536);
    final count = arena<ffi.Uint32>();
    final written = arena<ffi.Uint32>();
    while (true) {
      _checkCancellation(event);
      if (_read(source, bytes, 65536, count, ffi.nullptr) == 0) {
        throw _winFailure(_lastError());
      }
      if (count.value == 0) break;
      if (_write(target, bytes, count.value, written, ffi.nullptr) == 0 ||
          written.value != count.value) {
        throw _winFailure(_lastError());
      }
    }
    if (_flush(target) == 0) throw _winFailure(_lastError());
    return _physicalKey(target, arena);
  } finally {
    _close(target);
  }
});

void _checkCancellation(int? event) {
  if (event == null) return;
  switch (_waitEvent(event, 0)) {
    case 0:
      throw const ExecutionFailure(ExecutionIssue.cancelled);
    case 0x102:
      return;
    default:
      throw _winFailure(_lastError());
  }
}

final class _DigestResult implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

ExecutionFailure _winFailure(int code) => ExecutionFailure(switch (code) {
  2 || 3 || 80 || 183 => ExecutionIssue.conflict,
  5 || 32 || 33 => ExecutionIssue.permission,
  39 || 112 => ExecutionIssue.diskFull,
  1 || 17 || 50 || 87 => ExecutionIssue.unsupportedDestination,
  _ => ExecutionIssue.io,
}, 'Windows $code');
