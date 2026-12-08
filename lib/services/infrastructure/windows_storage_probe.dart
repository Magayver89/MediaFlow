import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import '../../core/windows_path.dart';

enum StorageState { notConfigured, writable, missing, denied, unavailable }

typedef StorageStatus = ({
  StorageState state,
  String? path,
  int? availableBytes,
});

abstract interface class StorageProbe {
  Future<StorageStatus> inspect(WindowsPath? destination);
}

final class WindowsStorageProbe implements StorageProbe {
  const WindowsStorageProbe();

  @override
  Future<StorageStatus> inspect(WindowsPath? destination) {
    if (destination == null) {
      return Future.value((
        state: StorageState.notConfigured,
        path: null,
        availableBytes: null,
      ));
    }
    final path = destination.value;
    return Isolate.run(() {
      final free = _freeBytes(path);
      var state = StorageState.unavailable;
      Directory? probe;
      File? marker;
      try {
        probe = Directory(path).createTempSync('.mediaflow-probe-');
        marker = File.fromUri(probe.uri.resolve('write-check'));
        marker.writeAsBytesSync([1], flush: true);
        state = StorageState.writable;
      } on FileSystemException catch (error) {
        state = switch (error.osError?.errorCode) {
          2 || 3 || 267 => StorageState.missing,
          5 || 19 || 65 => StorageState.denied,
          _ => StorageState.unavailable,
        };
      } finally {
        try {
          if (marker?.existsSync() ?? false) marker!.deleteSync();
          probe?.deleteSync();
        } on FileSystemException {
          state = StorageState.unavailable;
        }
      }
      return (state: state, path: path, availableBytes: free);
    });
  }
}

typedef _GetFreeNative =
    ffi.Int32 Function(
      ffi.Pointer<Utf16>,
      ffi.Pointer<ffi.Uint64>,
      ffi.Pointer<ffi.Uint64>,
      ffi.Pointer<ffi.Uint64>,
    );
typedef _GetFreeDart =
    int Function(
      ffi.Pointer<Utf16>,
      ffi.Pointer<ffi.Uint64>,
      ffi.Pointer<ffi.Uint64>,
      ffi.Pointer<ffi.Uint64>,
    );

int? _freeBytes(String path) => using((arena) {
  final provide = ffi.DynamicLibrary.open(
    'kernel32.dll',
  ).lookupFunction<_GetFreeNative, _GetFreeDart>('GetDiskFreeSpaceExW');
  final available = arena<ffi.Uint64>();
  final ok = provide(
    path.toNativeUtf16(allocator: arena),
    available,
    ffi.nullptr,
    ffi.nullptr,
  );
  return ok == 0 ? null : available.value;
});
