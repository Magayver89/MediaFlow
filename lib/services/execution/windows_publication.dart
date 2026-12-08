import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/execution/execution.dart';
import '../catalog/windows_planning_paths.dart';

/// Publica somente em NTFS local. Os handles de diretório permanecem abertos
/// sem FILE_SHARE_DELETE e o rename resolve o nome por handle, sem sobrescrever.
final class WindowsPublication {
  const WindowsPublication();

  Future<WindowsStage> createStage(ExecutionPlan plan) async {
    final locks = <int>[];
    try {
      final authorized = WindowsPath.parse(
        plan.directory.value,
        localOnly: true,
      );
      final parts = p.windows.split(authorized.value);
      final root = parts.first;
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
      return WindowsStage(plan, temporary, locks);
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

final class WindowsStage {
  WindowsStage(this.plan, this.directory, this._locks);
  final ExecutionPlan plan;
  final Directory directory;
  final List<int> _locks;
  bool _closed = false;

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
      final name = p.windows.basename(plan.file.value);
      if (previous != null) {
        _rename(previous, _locks.last, 'anterior.backup');
        displaced = true;
      }
      try {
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
        await complete(intent);
      } catch (_) {
        throw const ExecutionFailure(ExecutionIssue.database);
      }
    } finally {
      if (previous != null) _close(previous);
      _close(source);
    }
  }

  /// Copia para um arquivo independente enquanto a origem está aberta sem
  /// compartilhamento de escrita ou exclusão.
  Future<void> copyVerified(
    WindowsPath source,
    ArtifactStamp expected,
    WindowsPath destination,
  ) async {
    if (p.windows.dirname(destination.value).toLowerCase() !=
        directory.path.toLowerCase()) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    final handle = _openRegular(
      source.value,
      optional: true,
      deletable: false,
      singleLink: false,
    );
    if (handle == null) throw const ExecutionFailure(ExecutionIssue.reuse);
    try {
      final observed = await _stamp(handle, source.value);
      if (observed != expected) {
        throw const ExecutionFailure(ExecutionIssue.reuse);
      }
      final target = destination.value;
      await Isolate.run(() => _copy(handle, target));
    } finally {
      _close(handle);
    }
  }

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

int _pinDirectory(String path) => using((arena) {
  final handle = _open(
    path.toNativeUtf16(allocator: arena),
    _readAttributes | _traverse,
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

int? _openRegular(
  String path, {
  bool optional = false,
  bool deletable = true,
  bool writable = false,
  bool singleLink = true,
}) => using((arena) {
  final handle = _open(
    path.toNativeUtf16(allocator: arena),
    _genericRead | (deletable ? _delete : 0) | (writable ? _genericWrite : 0),
    _shareRead,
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
        try {
          File(path).openSync().closeSync();
        } on FileSystemException catch (failure) {
          final code = failure.osError?.errorCode;
          if ({2, 3}.contains(code)) return null;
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

Future<ArtifactStamp> _stamp(int handle, String path) async {
  final observation = await Isolate.run(() => _readStamp(handle));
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

(String, int, String) _readStamp(int handle) => using((arena) {
  final native = arena<ffi.Uint8>(24);
  if (_get(handle, 18, native, 24) == 0) throw _winFailure(_lastError());
  final key =
      'file-id:${native.asTypedList(24).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  final buffer = arena<ffi.Uint8>(65536);
  final count = arena<ffi.Uint32>();
  final recipient = _DigestResult();
  final digest = sha256.startChunkedConversion(recipient);
  var size = 0;
  while (true) {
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

void _copy(int source, String destination) => using((arena) {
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
      if (_read(source, bytes, 65536, count, ffi.nullptr) == 0) {
        throw _winFailure(_lastError());
      }
      if (count.value == 0) break;
      if (_write(target, bytes, count.value, written, ffi.nullptr) == 0 ||
          written.value != count.value) {
        throw _winFailure(_lastError());
      }
    }
  } finally {
    _close(target);
  }
});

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
