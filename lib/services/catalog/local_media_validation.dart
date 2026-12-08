import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/catalog_repository.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../engines/engine_manager.dart';
import '../process/process_runner.dart';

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
      final stat = await FileStat.stat(artifact.value);
      if (stat.type == FileSystemEntityType.notFound) {
        // FileStat also reports notFound on access errors. Open distinguishes them.
        final open = await File(artifact.value).open();
        await open.close();
        return ArtifactValidity.unknown;
      }
      if (stat.type != FileSystemEntityType.file ||
          stat.size <= 0 ||
          (record.bytes != null && stat.size != record.bytes)) {
        return ArtifactValidity.invalid;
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
            'format=format_name:stream=codec_type,codec_name,height,bit_rate',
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
      return validateProbe(report.stdout, record);
    } on FileSystemException catch (error) {
      return {2, 3}.contains(error.osError?.errorCode)
          ? ArtifactValidity.missing
          : ArtifactValidity.unknown;
    } on FormatException {
      return ArtifactValidity.unknown;
    }
  }
}

ArtifactValidity validateProbe(String json, PlannedHistory record) {
  final data = jsonDecode(json);
  if (data is! Map || data['format'] is! Map || data['streams'] is! List) {
    return ArtifactValidity.unknown;
  }
  final streams = (data['streams'] as List).whereType<Map>();
  final containers = data['format']['format_name'];
  if (containers is! String) return ArtifactValidity.unknown;
  final valid = switch (record.format) {
    'mp4' =>
      containers.split(',').contains('mp4') &&
          streams.any(
            (s) =>
                s['codec_type'] == 'video' &&
                s['height'] is int &&
                (s['height'] as int) > 0 &&
                (record.height == null || s['height'] == record.height),
          ),
    'mp3' =>
      containers.split(',').contains('mp3') &&
          streams.any(
            (s) =>
                s['codec_type'] == 'audio' &&
                s['codec_name'] == 'mp3' &&
                (record.bitrate == null ||
                    (int.tryParse('${s['bit_rate']}') ?? 0) ~/ 1000 ==
                        record.bitrate),
          ),
    _ => false,
  };
  return valid ? ArtifactValidity.valid : ArtifactValidity.invalid;
}
