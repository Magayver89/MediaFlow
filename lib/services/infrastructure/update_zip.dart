import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../core/windows_path.dart';
import '../execution/windows_publication.dart';
import 'official_releases.dart';

typedef _ZipEntry = ({
  String name,
  int offset,
  int method,
  int flags,
  int size,
  int compressed,
  int crc,
});
typedef ExtractedMember = ({String identity, String sha256});
const _badZip = UpdateFailure(UpdateProblem.integrity);

/// Extrai somente os arquivos que o contrato da distribuição exige. Nenhum
/// caminho de saída é escolhido pelo ZIP. A origem já deve estar atestada.
Future<Map<String, ExtractedMember>> extractUpdateZip(
  String zip,
  Map<String, String> expected,
  Set<String> otherExecutables, {
  Future<void> Function(String name, String identity)? register,
  bool exactFiles = false,
  bool manifestOnly = false,
}) => Isolate.run(() async {
  final source = File(zip).openSync();
  try {
    final entries = _readDirectory(
      source,
      manifestOnly ? null : {...expected.keys, ...otherExecutables},
    );
    if (exactFiles &&
        entries.keys
            .where((key) => !key.endsWith('/'))
            .any((key) => !expected.containsKey(key))) {
      throw _badZip;
    }
    final clock = Stopwatch()..start();
    final extracted = <String, ExtractedMember>{};
    for (final requirement in expected.entries) {
      final entry = entries[requirement.key];
      if (entry == null || entry.size == 0) throw _badZip;
      extracted[requirement.key] = await _extract(
        source,
        entry,
        WindowsPath.parse(requirement.value, localOnly: true),
        clock,
        register == null
            ? null
            : (identity) => register(requirement.key, identity),
      );
    }
    return extracted;
  } finally {
    source.closeSync();
  }
});

Map<String, _ZipEntry> _readDirectory(
  RandomAccessFile source,
  Set<String>? executablePaths,
) {
  final length = source.lengthSync();
  if (length < 22 || length > OfficialReleases.maxPackageBytes) throw _badZip;
  final start = (length - 65557).clamp(0, length);
  source.setPositionSync(start);
  final bytes = source.readSync(length - start);
  final end = ByteData.sublistView(bytes);
  int? eocd;
  for (var i = bytes.length - 22; i >= 0; i--) {
    if (end.getUint32(i, Endian.little) == 0x06054b50 &&
        i + 22 + end.getUint16(i + 20, Endian.little) == bytes.length) {
      eocd = i;
      break;
    }
  }
  if (eocd == null || end.getUint32(eocd + 4, Endian.little) != 0) {
    throw _badZip;
  }
  final count = end.getUint16(eocd + 10, Endian.little);
  final area = end.getUint32(eocd + 12, Endian.little);
  final offset = end.getUint32(eocd + 16, Endian.little);
  if (count < 1 ||
      count > 1024 ||
      count != end.getUint16(eocd + 8, Endian.little) ||
      area > 2 * 1024 * 1024 ||
      offset + area != start + eocd) {
    throw _badZip;
  }
  source.setPositionSync(offset);
  final central = source.readSync(area);
  final data = ByteData.sublistView(central);
  final entries = <String, _ZipEntry>{};
  final names = <String>{};
  final occupied = <int>{};
  var cursor = 0;
  var total = 0;
  for (var i = 0; i < count; i++) {
    if (cursor + 46 > area ||
        data.getUint32(cursor, Endian.little) != 0x02014b50) {
      throw _badZip;
    }
    final flags = data.getUint16(cursor + 8, Endian.little);
    final method = data.getUint16(cursor + 10, Endian.little);
    final crc = data.getUint32(cursor + 16, Endian.little);
    final compressed = data.getUint32(cursor + 20, Endian.little);
    final size = data.getUint32(cursor + 24, Endian.little);
    final nameLength = data.getUint16(cursor + 28, Endian.little);
    final extra = data.getUint16(cursor + 30, Endian.little);
    final comment = data.getUint16(cursor + 32, Endian.little);
    final disk = data.getUint16(cursor + 34, Endian.little);
    final attrs = data.getUint32(cursor + 38, Endian.little);
    final local = data.getUint32(cursor + 42, Endian.little);
    final start = cursor + 46;
    cursor = start + nameLength + extra + comment;
    final mode = (attrs >> 28) & 0xf;
    total += size;
    if (cursor > area ||
        nameLength == 0 ||
        nameLength > 240 ||
        disk != 0 ||
        !{0, 8}.contains(method) ||
        (flags & ~0x080e) != 0 ||
        !{0, 4, 8}.contains(mode) ||
        (attrs & 0x0400) != 0 ||
        local + 30 + compressed > offset ||
        !occupied.add(local) ||
        size > 192 * 1024 * 1024 ||
        total > 512 * 1024 * 1024 ||
        size > (compressed + 1024) * 300) {
      throw _badZip;
    }
    final String name;
    try {
      name = utf8.decode(central.sublist(start, start + nameLength));
      final parts =
          (name.endsWith('/') ? name.substring(0, name.length - 1) : name)
              .split('/');
      for (final part in parts) {
        if (part.isEmpty ||
            part == '.' ||
            part == '..' ||
            part.contains(r'\')) {
          throw _badZip;
        }
        WindowsPath.parse('C:\\$part', localOnly: true);
      }
    } on FormatException {
      throw _badZip;
    }
    final directory = name.endsWith('/');
    final key = (directory ? name.substring(0, name.length - 1) : name)
        .toLowerCase();
    if (!names.add(key) ||
        (directory && size != 0) ||
        (mode == 4 && !directory) ||
        (!directory &&
            RegExp(r'\.(exe|dll|msi|cmd|bat|ps1|com|scr|vbs)$').hasMatch(key) &&
            executablePaths != null &&
            !executablePaths.contains(name))) {
      throw _badZip;
    }
    entries[name] = (
      name: name,
      offset: local,
      method: method,
      flags: flags,
      size: size,
      compressed: compressed,
      crc: crc,
    );
  }
  if (cursor != area) throw _badZip;
  final localEntries = entries.values.toList()
    ..sort((a, b) => a.offset.compareTo(b.offset));
  for (var i = 0; i < localEntries.length; i++) {
    final next = i + 1 == localEntries.length
        ? offset
        : localEntries[i + 1].offset;
    final entry = localEntries[i];
    final body = _localData(source, entry);
    final dataEnd = body + entry.compressed;
    if (dataEnd > next) throw _badZip;
    if ((entry.flags & 8) != 0) {
      source.setPositionSync(dataEnd);
      final length = next - dataEnd;
      if (!{12, 16}.contains(length)) throw _badZip;
      final descriptor = ByteData.sublistView(source.readSync(length));
      final start = length == 16 ? 4 : 0;
      if ((length == 16 &&
              descriptor.getUint32(0, Endian.little) != 0x08074b50) ||
          descriptor.getUint32(start, Endian.little) != entry.crc ||
          descriptor.getUint32(start + 4, Endian.little) != entry.compressed ||
          descriptor.getUint32(start + 8, Endian.little) != entry.size) {
        throw _badZip;
      }
    }
  }
  return entries;
}

int _localData(RandomAccessFile source, _ZipEntry entry) {
  source.setPositionSync(entry.offset);
  final header = ByteData.sublistView(source.readSync(30));
  final nameLength = header.getUint16(26, Endian.little);
  final extra = header.getUint16(28, Endian.little);
  if (header.getUint32(0, Endian.little) != 0x04034b50 ||
      header.getUint16(6, Endian.little) != entry.flags ||
      header.getUint16(8, Endian.little) != entry.method ||
      nameLength > 240 ||
      utf8.decode(source.readSync(nameLength)) != entry.name ||
      (entry.method == 0 && entry.compressed != entry.size)) {
    throw _badZip;
  }
  if ((entry.flags & 8) == 0 &&
      (header.getUint32(14, Endian.little) != entry.crc ||
          header.getUint32(18, Endian.little) != entry.compressed ||
          header.getUint32(22, Endian.little) != entry.size)) {
    throw _badZip;
  }
  return source.positionSync() + extra;
}

Future<ExtractedMember> _extract(
  RandomAccessFile source,
  _ZipEntry entry,
  WindowsPath file,
  Stopwatch clock,
  Future<void> Function(String)? register,
) async {
  source.setPositionSync(_localData(source, entry));
  final output = NewLocalFile(file);
  try {
    await register?.call(output.identity);
    final digest = _DigestSink();
    final sink = _BoundedZipSink(
      output,
      entry.size,
      sha256.startChunkedConversion(digest),
    );
    final decoder = entry.method == 0
        ? sink
        : ZLibDecoder(raw: true).startChunkedConversion(sink);
    var remaining = entry.compressed;
    while (remaining > 0) {
      if (clock.elapsed > const Duration(minutes: 2)) throw _badZip;
      final chunk = source.readSync(remaining.clamp(0, 64 * 1024));
      if (chunk.isEmpty) throw _badZip;
      remaining -= chunk.length;
      decoder.add(chunk);
    }
    decoder.close();
    if (sink.written != entry.size || (sink.crc ^ 0xffffffff) != entry.crc) {
      throw _badZip;
    }
    output.flush();
    return (identity: output.identity, sha256: digest.digest!.toString());
  } finally {
    output.close();
  }
}

final class _BoundedZipSink implements Sink<List<int>> {
  _BoundedZipSink(this.output, this.limit, this.hasher);
  final NewLocalFile output;
  final int limit;
  final Sink<List<int>> hasher;
  int written = 0;
  int crc = 0xffffffff;
  static final _table = [for (var i = 0; i < 256; i++) _entry(i)];

  static int _entry(int byte) {
    for (var i = 0; i < 8; i++) {
      byte = (byte & 1) == 0 ? byte >> 1 : 0xedb88320 ^ (byte >> 1);
    }
    return byte;
  }

  @override
  void add(List<int> data) {
    written += data.length;
    if (written > limit) throw _badZip;
    for (final value in data) {
      crc = _table[(crc ^ value) & 0xff] ^ (crc >> 8);
    }
    hasher.add(data);
    output.write(data);
  }

  @override
  void close() => hasher.close();
}

final class _DigestSink implements Sink<Digest> {
  Digest? digest;
  @override
  void add(Digest value) => digest = value;
  @override
  void close() {}
}
