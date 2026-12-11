import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/catalog_repository.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../engines/engine_manager.dart';
import '../process/process_runner.dart';
import 'artifact_observation.dart';

const mediaProbeEntries =
    'format=format_name,duration,size:format_tags=major_brand:'
    'stream=codec_type,codec_name,width,height,bit_rate,duration:stream_disposition=attached_pic';

enum ArtifactValidity { valid, missing, invalid, unknown }

abstract interface class MediaValidation {
  Future<ArtifactValidity> verify(PlannedHistory record);
}

final class LocalMediaValidation implements MediaValidation {
  const LocalMediaValidation(this._settings, this._engines, this._runner);
  final InfrastructureSettingsRepository _settings;
  final EngineManager _engines;
  final ProcessRunner _runner;

  @override
  Future<ArtifactValidity> verify(PlannedHistory record) async {
    final artifact = record.artifact;
    if (artifact == null) return ArtifactValidity.missing;
    try {
      final file = File(artifact.value);
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.notFound) {
        // O código de erro de abertura distingue ausência de falta de acesso.
        final open = await file.open();
        await open.close();
        return ArtifactValidity.unknown;
      }
      if (stat.type != FileSystemEntityType.file || stat.size <= 0) {
        return ArtifactValidity.invalid;
      }
      if (await FileSystemEntity.type(artifact.value, followLinks: false) !=
          FileSystemEntityType.file) {
        return ArtifactValidity.unknown;
      }
      final probe = await _engines.resolveEngine(
        EngineKind.ffprobe,
        await _settings.load(),
      );
      final exe = probe.executable;
      if (exe == null) return ArtifactValidity.unknown;
      final report = await _runner.run(
        ProcessRequest(
          executable: exe,
          workingDirectory: WindowsPath.parse(p.windows.dirname(exe.value)),
          timeout: const Duration(seconds: 12),
          arguments: [
            '-v',
            'error',
            '-protocol_whitelist',
            'file',
            '-show_entries',
            mediaProbeEntries,
            '-of',
            'json',
            '-i',
            artifact.value,
          ],
        ),
      );
      if (report.outcome != ProcessOutcome.exited || report.truncated) {
        return ArtifactValidity.unknown;
      }
      if (report.exitCode != 0) {
        final error = report.stderr.toLowerCase();
        return error.contains('invalid data') ||
                error.contains('moov atom not found')
            ? ArtifactValidity.invalid
            : ArtifactValidity.unknown;
      }
      if (!await matchesEbmlContainer(artifact.value, record.format)) {
        return ArtifactValidity.invalid;
      }
      if (record.ambiguous) return ArtifactValidity.unknown;
      if (record.sha256 == null || record.physicalKey == null) {
        // Um arquivo estruturalmente válido pode pertencer a outro vídeo.
        final structural = validateProbe(
          report.stdout,
          MediaExpectation(format: record.format),
          diskBytes: stat.size,
        );
        return structural == ArtifactValidity.valid
            ? ArtifactValidity.unknown
            : structural;
      }
      final observed = await observeArtifact(artifact);
      if (observed == null ||
          observed.bytes != stat.size ||
          observed.modifiedMicros != stat.modified.microsecondsSinceEpoch ||
          observed.sha256 != record.sha256 ||
          observed.physicalKey != record.physicalKey) {
        return ArtifactValidity.unknown;
      }
      return validateProbe(
        report.stdout,
        record.expectation,
        diskBytes: stat.size,
      );
    } on FileSystemException catch (error) {
      return {2, 3}.contains(error.osError?.errorCode)
          ? ArtifactValidity.missing
          : ArtifactValidity.unknown;
    } on FormatException {
      return ArtifactValidity.unknown;
    }
  }
}

/// FFprobe chama o demuxer compartilhado de matroska,webm. O DocType EBML
/// distingue os dois contêineres com uma leitura limitada ao cabeçalho.
Future<bool> matchesEbmlContainer(String path, String extension) async {
  if (extension != 'webm' && extension != 'mkv') return true;
  final handle = await File(path).open();
  final List<int> header;
  try {
    header = await handle.read(4096);
  } finally {
    await handle.close();
  }
  var position = 0;
  int? readVint({required bool keepMarker, required int maximumWidth}) {
    if (position >= header.length) return null;
    final first = header[position++];
    var width = 1;
    var marker = 128;
    while (marker > 0 && first & marker == 0) {
      marker >>= 1;
      width++;
    }
    if (width > maximumWidth || position + width - 1 > header.length) {
      return null;
    }
    var value = keepMarker ? first : first & (marker - 1);
    for (var i = 1; i < width; i++) {
      value = (value << 8) | header[position++];
    }
    return value;
  }

  if (readVint(keepMarker: true, maximumWidth: 4) != 0x1a45dfa3) return false;
  final size = readVint(keepMarker: false, maximumWidth: 4);
  if (size == null || size > header.length - position) return false;
  final end = position + size;
  while (position < end) {
    final id = readVint(keepMarker: true, maximumWidth: 4);
    final length = readVint(keepMarker: false, maximumWidth: 4);
    if (id == null || length == null || length > end - position) return false;
    if (id == 0x4282) {
      final type = String.fromCharCodes(
        header.sublist(position, position + length),
      );
      return type == (extension == 'webm' ? 'webm' : 'matroska');
    }
    position += length;
  }
  return false;
}

/// Inspeção estrutural. O resultado depende da resposta do FFprobe e dos
/// critérios declarados, sem testar a decodificação integral do arquivo.
ArtifactValidity validateProbe(
  String json,
  MediaExpectation expected, {
  int? diskBytes,
}) {
  final Object? data;
  try {
    data = jsonDecode(json);
  } on FormatException {
    return ArtifactValidity.unknown;
  }
  if (data is! Map || data['format'] is! Map || data['streams'] is! List) {
    return ArtifactValidity.unknown;
  }
  final format = data['format'] as Map;
  final streams = data['streams'] as List;
  final containers = format['format_name'];
  if (containers is! String ||
      containers.isEmpty ||
      streams.any(
        (stream) => stream is! Map || stream['codec_type'] is! String,
      )) {
    return ArtifactValidity.unknown;
  }
  final aliases = containers.split(',');
  final expectedContainer = expected.format == 'mkv'
      ? 'matroska'
      : expected.format;
  if (!aliases.contains(expectedContainer)) {
    return ArtifactValidity.invalid;
  }
  if (expected.format == 'mp4') {
    final tags = format['tags'];
    final brand = tags is Map ? tags['major_brand'] : null;
    if (brand is! String || brand.trim().isEmpty) {
      return ArtifactValidity.unknown;
    }
    final normalized = brand.trim().toLowerCase();
    if (normalized == 'qt' ||
        normalized == 'm4a' ||
        normalized.startsWith('3g')) {
      return ArtifactValidity.invalid;
    }
    if (!RegExp(
      r'^(isom|iso[0-9]|mp4[12]|avc1|av01|dash|m4v|msnv)$',
    ).hasMatch(normalized)) {
      return ArtifactValidity.unknown;
    }
  }

  final size = _integer(format['size']);
  if (size == null) return ArtifactValidity.unknown;
  if (size <= 0 ||
      (expected.bytes != null && size != expected.bytes) ||
      (diskBytes != null && size != diskBytes)) {
    return ArtifactValidity.invalid;
  }
  final duration = _number(format['duration']);
  if (duration == null) return ArtifactValidity.unknown;
  if (duration <= 0 ||
      (expected.durationMs != null &&
          (duration * 1000 - expected.durationMs!).abs() >
              math.max(1000, expected.durationMs! * 0.02))) {
    return ArtifactValidity.invalid;
  }

  final typed = streams.cast<Map>();
  final video = typed
      .where((stream) => stream['codec_type'] == 'video')
      .toList();
  final audio = typed
      .where((stream) => stream['codec_type'] == 'audio')
      .toList();
  int? picture(Map stream) {
    final disposition = stream['disposition'];
    return disposition is Map ? _integer(disposition['attached_pic']) : null;
  }

  if (video.any((stream) => !{0, 1}.contains(picture(stream)))) {
    return ArtifactValidity.unknown;
  }
  final moving = video.where((stream) => picture(stream) == 0).toList();
  if ((expected.format != 'mp3' && moving.isEmpty) ||
      (expected.format == 'mp3' && (audio.isEmpty || moving.isNotEmpty)) ||
      (expected.audio == AudioExpectation.required && audio.isEmpty) ||
      (expected.audio == AudioExpectation.absent && audio.isNotEmpty)) {
    return ArtifactValidity.invalid;
  }
  final expectedAudio = expected.format == 'mp3' ? 'mp3' : expected.audioCodec;
  if ([...moving, ...audio].any((stream) {
    final codec = stream['codec_name'];
    return codec is! String || codec.isEmpty || codec == 'unknown';
  })) {
    return ArtifactValidity.unknown;
  }
  if (expectedAudio != null &&
      !audio.any((stream) => stream['codec_name'] == expectedAudio)) {
    return ArtifactValidity.invalid;
  }
  if (moving.any(
    (stream) =>
        _integer(stream['height']) == null || _integer(stream['width']) == null,
  )) {
    return ArtifactValidity.unknown;
  }
  if (expected.format != 'mp3' &&
      !moving.any(
        (stream) =>
            _integer(stream['height'])! > 0 &&
            _integer(stream['width'])! > 0 &&
            (expected.height == null ||
                _integer(stream['height']) == expected.height) &&
            (expected.videoCodec == null ||
                stream['codec_name'] == expected.videoCodec),
      )) {
    return ArtifactValidity.invalid;
  }
  if (expected.bitrateKbps != null) {
    final relevant = expected.format == 'mp3'
        ? audio.where((stream) => stream['codec_name'] == 'mp3')
        : moving.where(
            (stream) =>
                (expected.height == null ||
                    _integer(stream['height']) == expected.height) &&
                (expected.videoCodec == null ||
                    stream['codec_name'] == expected.videoCodec),
          );
    final knownRates = relevant
        .map((stream) => _integer(stream['bit_rate']))
        .nonNulls;
    if (knownRates.isEmpty) return ArtifactValidity.unknown;
    if (!knownRates.any(
      (rate) => rate > 0 && (rate / 1000).round() == expected.bitrateKbps,
    )) {
      return ArtifactValidity.invalid;
    }
  }
  return ArtifactValidity.valid;
}

int? _integer(Object? value) => switch (value) {
  int number => number,
  String text => int.tryParse(text),
  _ => null,
};
double? _number(Object? value) {
  final number = switch (value) {
    num number => number.toDouble(),
    String text => double.tryParse(text),
    _ => null,
  };
  return number?.isFinite == true ? number : null;
}
