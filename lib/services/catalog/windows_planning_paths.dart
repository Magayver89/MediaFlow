import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/native_output.dart';

typedef PlannedPath = ({
  WindowsPath directory,
  WindowsPath file,
  String directoryKey,
  String fileKey,
  String? physicalFileKey,
  bool fileExists,
  bool adjusted,
});

abstract interface class PlanningPaths {
  Future<(WindowsPath, String)> directory(WindowsPath root, String? folder);
  Future<PlannedPath> file(
    WindowsPath root,
    String? folder,
    String stem,
    String extension, {
    bool explicit = false,
  });
}

final _forbidden = RegExp(r'[<>:"/\\|?*\x00-\x1f]');
final _reserved = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³]|CONIN\$|CONOUT\$)(?: *\.|$)',
  caseSensitive: false,
);
final _ending = RegExp(r'[. ]+$');

String safeWindowsName(String raw, {bool explicit = false}) {
  if (raw.trim().isEmpty || raw == '.' || raw == '..') {
    throw const FormatException('Informe um título ou nome de pasta válido.');
  }
  var name = raw.replaceAll(_forbidden, '-').replaceFirst(_ending, '');
  if (name.isEmpty || name == '.' || name == '..') {
    throw const FormatException('Informe um nome válido para o destino.');
  }
  if (_reserved.hasMatch(name)) name = '_$name';
  if (explicit && name != raw) {
    throw const FormatException(
      'O nome editado contém caracteres ou termos reservados do Windows.',
    );
  }
  if (name.length > 255) {
    throw const FormatException(
      'O nome ultrapassa o limite de um componente Windows.',
    );
  }
  return name;
}

final class WindowsPlanningPaths implements PlanningPaths {
  const WindowsPlanningPaths();

  @override
  Future<(WindowsPath, String)> directory(
    WindowsPath root,
    String? folder,
  ) async {
    final canonical = await _realPath(Directory(root.value));
    final directory = folder == null ? root : _under(root, folder);
    final type = await FileSystemEntity.type(
      directory.value,
      followLinks: false,
    );
    if (type != FileSystemEntityType.notFound &&
        !await Directory(directory.value).exists()) {
      throw const FormatException(
        'A pasta planejada está ocupada por outro tipo de arquivo.',
      );
    }
    final physical = folder == null
        ? canonical
        : type == FileSystemEntityType.notFound
        ? _under(canonical, folder)
        : await _realPath(Directory(directory.value));
    if (folder != null &&
        !p.windows.isWithin(canonical.identity, physical.identity)) {
      throw const FormatException(
        'A pasta resolve para fora do destino escolhido.',
      );
    }
    return (directory, physical.identity);
  }

  @override
  Future<PlannedPath> file(
    WindowsPath root,
    String? folder,
    String stem,
    String extension, {
    bool explicit = false,
  }) async {
    if (!libraryMediaExtensions.contains(extension)) {
      throw const FormatException('Formato de saída inválido.');
    }
    final name = safeWindowsName(stem, explicit: explicit);
    if (name.length + extension.length + 1 > 255) {
      throw const FormatException(
        'O título com a extensão ultrapassa o limite do Windows.',
      );
    }
    final (target, key) = await directory(root, folder);
    final file = _under(target, '$name.$extension');
    final type = await FileSystemEntity.type(file.value, followLinks: false);
    if (type == FileSystemEntityType.link ||
        (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.file)) {
      throw const FormatException(
        'O arquivo planejado está ocupado por um link ou pasta.',
      );
    }
    return (
      directory: target,
      file: file,
      directoryKey: key,
      fileKey: p.windows.join(key, '$name.$extension').toLowerCase(),
      physicalFileKey: type == FileSystemEntityType.file
          ? await physicalFileIdentity(file)
          : null,
      fileExists: type == FileSystemEntityType.file,
      adjusted: name != stem,
    );
  }

  WindowsPath _under(WindowsPath parent, String part) {
    final path = WindowsPath.parse(p.windows.join(parent.value, part));
    if (path.value.length > 259 ||
        !p.windows.isWithin(parent.identity, path.identity)) {
      throw const FormatException(
        'O caminho é longo demais ou sai do destino autorizado.',
      );
    }
    return path;
  }
}

Future<WindowsPath> _realPath(FileSystemEntity entity) async {
  var path = await entity.resolveSymbolicLinks();
  if (path.startsWith(r'\\?\UNC\')) {
    path = r'\\' + path.substring(8);
  } else if (path.startsWith(r'\\?\')) {
    path = path.substring(4);
  }
  return WindowsPath.parse(path);
}

Future<String> physicalFileIdentity(WindowsPath file) async {
  final path = file.value;
  final id = await Isolate.run(() => _readFileId(path));
  return id ?? (await _realPath(File(path))).identity;
}

final _kernel = ffi.DynamicLibrary.open('kernel32.dll');
final _openFile = _kernel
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
final _fileInfo = _kernel
    .lookupFunction<
      ffi.Int32 Function(
        ffi.IntPtr,
        ffi.Int32,
        ffi.Pointer<ffi.Uint8>,
        ffi.Uint32,
      ),
      int Function(int, int, ffi.Pointer<ffi.Uint8>, int)
    >('GetFileInformationByHandleEx');
final _close = _kernel
    .lookupFunction<ffi.Int32 Function(ffi.IntPtr), int Function(int)>(
      'CloseHandle',
    );

String? _readFileId(String path) => using((arena) {
  const readAttributes = 0x80;
  const shareReadWriteDelete = 7;
  const openExisting = 3;
  const fileIdInfo = 18;
  const size =
      24; // Número de série de 64 bits seguido pelo identificador de 128 bits.
  final handle = _openFile(
    path.toNativeUtf16(allocator: arena),
    readAttributes,
    shareReadWriteDelete,
    ffi.nullptr,
    openExisting,
    0,
    0,
  );
  if (handle == -1) return null;
  try {
    final id = arena<ffi.Uint8>(size);
    if (_fileInfo(handle, fileIdInfo, id, size) == 0) return null;
    return 'file-id:${id.asTypedList(size).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
  } finally {
    _close(handle);
  }
});
