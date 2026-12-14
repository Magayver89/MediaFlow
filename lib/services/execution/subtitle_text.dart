import 'dart:convert';
import 'dart:io';

import '../../domain/catalog/planning.dart';

const maxSubtitleBytes = 4 * 1024 * 1024;

Future<bool> validateSubtitle(
  File file,
  SubtitleFormat format, {
  int? durationMs,
}) async {
  final size = await file.length();
  if (size <= 0 || size > maxSubtitleBytes) return false;
  try {
    return subtitleStructure(
      utf8.decode(await file.readAsBytes()),
      format,
      durationMs: durationMs,
    );
  } on FormatException {
    return false;
  }
}

bool subtitleStructure(String input, SubtitleFormat format, {int? durationMs}) {
  if (input.isEmpty ||
      input.contains(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFD]'))) {
    return false;
  }
  final text = input
      .replaceFirst('\ufeff', '')
      .replaceAll('\r\n', '\n')
      .trimRight();
  if (text.contains('\r')) return false;
  final web = format == SubtitleFormat.vtt;
  final blocks = text.split(RegExp(r'\n[ \t]*\n'));
  if (web &&
      !RegExp(r'^WEBVTT(?:[ \t][^\n]*)?(?:\n|$)').hasMatch(blocks.first)) {
    return false;
  }
  var total = 0;
  var previous = -1;
  final timestamp = web
      ? r'(?:\d{2,}:)?[0-5]\d:[0-5]\d\.\d{3}'
      : r'\d{2,}:[0-5]\d:[0-5]\d,\d{3}';
  final line = RegExp(
    '^($timestamp)[ \t]+-->[ \t]+($timestamp)${web ? r'(?:[ \t]+[^<>\n]+)?' : ''}\$',
  );
  for (final block in blocks.skip(web ? 1 : 0)) {
    final lines = block.split('\n');
    if (web &&
        (lines.first == 'STYLE' ||
            lines.first == 'REGION' ||
            lines.first == 'NOTE' ||
            lines.first.startsWith('NOTE '))) {
      continue;
    }
    final first = line.firstMatch(lines.first);
    final offset = web && first != null ? 0 : 1;
    if (lines.length < offset + 2 ||
        (!web && !RegExp(r'^\d{1,9}$').hasMatch(lines.first.trim()))) {
      return false;
    }
    final match = offset == 0 ? first : line.firstMatch(lines[offset]);
    if (match == null ||
        lines.skip(offset + 1).every((value) => value.trim().isEmpty)) {
      return false;
    }
    final begin = _milliseconds(match[1]!);
    final end = _milliseconds(match[2]!);
    if (begin < previous ||
        end <= begin ||
        (durationMs != null && end > durationMs + 2000) ||
        ++total > 100000) {
      return false;
    }
    previous = begin;
  }
  return total > 0;
}

int _milliseconds(String value) {
  final parts = value.split(RegExp(r'[:,.]')).map(int.parse).toList();
  final seconds = parts[parts.length - 2];
  final minutes = parts[parts.length - 3];
  final hours = parts.length == 4 ? parts.first : 0;
  return ((hours * 60 + minutes) * 60 + seconds) * 1000 + parts.last;
}
