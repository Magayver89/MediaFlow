import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import '../../core/windows_path.dart';
import 'engine_manager.dart';

final class WindowsEngineFiles implements EngineFiles {
  const WindowsEngineFiles();

  @override
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  }) async {
    EngineProbe reject(EngineState state) => (state: state, executable: null);
    if (!path.value.toLowerCase().endsWith('.exe')) {
      return reject(EngineState.invalid);
    }
    try {
      final original = File(
        WindowsPath.parse(path.value, localOnly: true).value,
      );
      final executable = WindowsPath.parse(
        await original.resolveSymbolicLinks(),
        localOnly: true,
      );
      if (!executable.value.toLowerCase().endsWith('.exe')) {
        return reject(EngineState.invalid);
      }
      if (trustedDirectory != null) {
        final root = WindowsPath.parse(
          await Directory(trustedDirectory.value).resolveSymbolicLinks(),
          localOnly: true,
        );
        if (!p.windows.isWithin(root.identity, executable.identity)) {
          return reject(EngineState.invalid);
        }
      }
      if (await FileSystemEntity.type(executable.value) ==
          FileSystemEntityType.directory) {
        return reject(EngineState.invalid);
      }
      final file = await File(executable.value).open();
      try {
        final dos = await file.read(64);
        if (dos.length != 64 || dos[0] != 0x4d || dos[1] != 0x5a) {
          return reject(EngineState.invalid);
        }
        final peOffset = ByteData.sublistView(dos).getUint32(60, Endian.little);
        if (peOffset < 64 || peOffset + 26 > await file.length()) {
          return reject(EngineState.invalid);
        }
        await file.setPosition(peOffset);
        final header = ByteData.sublistView(await file.read(26));
        if (header.lengthInBytes != 26 ||
            header.getUint32(0, Endian.little) != 0x4550) {
          return reject(EngineState.invalid);
        }
        final flags = header.getUint16(22, Endian.little);
        if ((flags & 2) == 0 || (flags & 0x2000) != 0) {
          return reject(EngineState.invalid);
        }
        if (header.getUint16(4, Endian.little) != 0x8664 ||
            header.getUint16(24, Endian.little) != 0x20b) {
          return reject(EngineState.incompatible);
        }
      } finally {
        await file.close();
      }
      return (state: EngineState.available, executable: executable);
    } on FormatException {
      return reject(EngineState.invalid);
    } on FileSystemException catch (error) {
      return reject(switch (error.osError?.errorCode) {
        2 || 3 => EngineState.missing,
        5 || 32 || 65 => EngineState.permissionDenied,
        123 || 267 => EngineState.invalid,
        _ => EngineState.executionError,
      });
    }
  }
}
