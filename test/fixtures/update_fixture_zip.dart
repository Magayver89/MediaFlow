import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

Uint8List updateFixtureZip(Map<String, List<int>> entries) {
  final files = BytesBuilder();
  final directory = BytesBuilder();
  for (final MapEntry(key: name, value: data) in entries.entries) {
    final encodedName = ascii.encode(name);
    final compressed = ZLibEncoder(raw: true).convert(data);
    final gzipData = Uint8List.fromList(gzip.encode(data));
    final crc = ByteData.sublistView(
      gzipData,
    ).getUint32(gzipData.length - 8, Endian.little);
    final offset = files.length;
    final header = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(8, 8, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, compressed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, encodedName.length, Endian.little);
    files
      ..add(header.buffer.asUint8List())
      ..add(encodedName)
      ..add(compressed);
    final entry = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(10, 8, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, compressed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, encodedName.length, Endian.little)
      ..setUint32(42, offset, Endian.little);
    directory
      ..add(entry.buffer.asUint8List())
      ..add(encodedName);
  }
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, directory.length, Endian.little)
    ..setUint32(16, files.length, Endian.little);
  files
    ..add(directory.takeBytes())
    ..add(end.buffer.asUint8List());
  return files.takeBytes();
}

List<int> applicationFixtureArchive({required int schema}) {
  final pe = ByteData(96)
    ..setUint16(0, 0x5a4d, Endian.little)
    ..setUint32(60, 64, Endian.little)
    ..setUint32(64, 0x4550, Endian.little)
    ..setUint16(68, 0x8664, Endian.little)
    ..setUint16(86, 2, Endian.little)
    ..setUint16(88, 0x20b, Endian.little);
  final files = {
    for (final name in const [
      'MediaFlow.exe',
      'MediaFlowProcessHost.exe',
      'flutter_windows.dll',
      'sqlite3.dll',
      'data/app.so',
      'data/icudtl.dat',
      'data/flutter_assets/AssetManifest.bin',
    ])
      name: name.endsWith('.exe') ? pe.buffer.asUint8List() : const [1],
  };
  return updateFixtureZip({
    ...files,
    'mediaflow-update.json': utf8.encode(
      jsonEncode({
        'format': 1,
        'project': 'Magayver89/MediaFlow',
        'version': '0.1.1',
        'architecture': 'windows-x64',
        'schema': schema,
        'files': [
          for (final entry in files.entries)
            {
              'path': entry.key,
              'bytes': entry.value.length,
              'sha256': sha256.convert(entry.value).toString(),
            },
        ],
      }),
    ),
  });
}
