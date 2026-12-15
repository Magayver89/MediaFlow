import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../domain/infrastructure/access_configuration.dart';

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

typedef _CryptNative =
    Int32 Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Blob>,
    );
typedef _Crypt =
    int Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_Blob>,
    );

final class WindowsReferenceVault implements ReferenceVault {
  const WindowsReferenceVault();

  static final _module = DynamicLibrary.open('Crypt32.dll');
  static final _protect = _module.lookupFunction<_CryptNative, _Crypt>(
    'CryptProtectData',
  );
  static final _unprotect = _module.lookupFunction<_CryptNative, _Crypt>(
    'CryptUnprotectData',
  );
  static final _free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');

  @override
  Uint8List protect(String value) => _apply(utf8.encode(value), _protect);

  @override
  String reveal(Uint8List value) => utf8.decode(_apply(value, _unprotect));

  Uint8List _apply(List<int> bytes, _Crypt operation) => using((arena) {
    final input = arena<_Blob>();
    final output = arena<_Blob>();
    final buffer = arena<Uint8>(bytes.length);
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    input.ref
      ..data = buffer
      ..size = bytes.length;
    try {
      const noUi = 1;
      if (operation(input, nullptr, nullptr, nullptr, nullptr, noUi, output) ==
              0 ||
          output.ref.data == nullptr ||
          output.ref.size > 16384) {
        throw const AccessFailure(AccessProblem.protectedReference);
      }
      return Uint8List.fromList(output.ref.data.asTypedList(output.ref.size));
    } finally {
      buffer.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      if (output.ref.data != nullptr) {
        if (output.ref.size <= 16384) {
          output.ref.data
              .asTypedList(output.ref.size)
              .fillRange(0, output.ref.size, 0);
        }
        _free(output.ref.data.cast());
      }
    }
  });
}
