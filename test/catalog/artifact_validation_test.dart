import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/catalog/catalog_repository.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/services/catalog/artifact_observation.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/process/process_runner.dart';

import '../support/process_fakes.dart';

const _moving = {
  'codec_type': 'video',
  'codec_name': 'h264',
  'width': 1280,
  'height': 720,
  'bit_rate': '192000',
  'disposition': {'attached_pic': 0},
};
const _cover = {
  'codec_type': 'video',
  'codec_name': 'mjpeg',
  'width': 1280,
  'height': 720,
  'disposition': {'attached_pic': 1},
};
const _aac = {'codec_type': 'audio', 'codec_name': 'aac', 'bit_rate': '128000'};
const _mp3 = {'codec_type': 'audio', 'codec_name': 'mp3', 'bit_rate': '192000'};

String _json(
  List<Object> streams, {
  String format = 'mov,mp4',
  Object size = '5',
  Object duration = '4.0',
  String? brand = 'isom',
}) => jsonEncode({
  'format': {
    'format_name': format,
    'size': size,
    'duration': duration,
    if (brand != null) 'tags': {'major_brand': brand},
  },
  'streams': streams,
});

final class _Settings implements InfrastructureSettingsRepository {
  @override
  Future<InfrastructureSettings> load() async => InfrastructureSettings({
    InfrastructurePath.ffprobe: WindowsPath.parse(r'C:\fixture\ffprobe.exe'),
  });
  @override
  Future<void> setPath(InfrastructurePath key, WindowsPath? path) =>
      throw UnimplementedError();
}

final class _Engines implements EngineFiles {
  @override
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  }) async => (state: EngineState.available, executable: path);
}

void main() {
  test('MP4 distingue capa de vídeo, codec, tamanho, resolução e duração', () {
    const rule = MediaExpectation(
      format: 'mp4',
      bytes: 5,
      height: 720,
      durationMs: 4000,
      videoCodec: 'h264',
    );
    expect(
      validateProbe(_json([_moving, _cover, _aac]), rule, diskBytes: 5),
      ArtifactValidity.valid,
    );
    expect(
      validateProbe(_json([_aac, _cover]), rule),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_moving], brand: 'qt  '), rule),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_moving], brand: '3gp6'), rule),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_moving], brand: null), rule),
      ArtifactValidity.unknown,
    );
    expect(
      validateProbe(
        _json([
          {..._moving, 'height': 480},
        ]),
        rule,
      ),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(
        _json([
          {..._moving, 'codec_name': 'vp9'},
        ]),
        rule,
      ),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_moving], size: 0), rule),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_moving], size: 4), rule),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_moving], duration: '1.0'), rule),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_moving], duration: 'N/A'), rule),
      ArtifactValidity.unknown,
    );
    expect(
      validateProbe(
        _json([
          {..._moving, 'disposition': {}},
        ]),
        rule,
      ),
      ArtifactValidity.unknown,
    );
    expect(validateProbe('{bad JSON', rule), ArtifactValidity.unknown);
    expect(
      validateProbe(_json(['malformado']), rule),
      ArtifactValidity.unknown,
    );
  });

  test(
    'MP4 admite vídeo mudo quando previsto e exige áudio real quando declarado',
    () {
      const required = MediaExpectation(
        format: 'mp4',
        audio: AudioExpectation.required,
        audioCodec: 'aac',
      );
      const absent = MediaExpectation(
        format: 'mp4',
        audio: AudioExpectation.absent,
      );
      expect(validateProbe(_json([_moving]), absent), ArtifactValidity.valid);
      expect(
        validateProbe(_json([_moving, _cover]), required),
        ArtifactValidity.invalid,
      );
      expect(
        validateProbe(_json([_moving, _aac]), required),
        ArtifactValidity.valid,
      );
      expect(
        validateProbe(_json([_moving, _mp3]), required),
        ArtifactValidity.invalid,
      );
      expect(
        validateProbe(_json([_moving, _aac]), absent),
        ArtifactValidity.invalid,
      );
    },
  );

  test('MP3 exige codec, bitrate e áudio e aceita capa', () {
    const expectation = MediaExpectation(format: 'mp3', bitrateKbps: 192);
    expect(
      validateProbe(_json([_mp3, _cover], format: 'mp3'), expectation),
      ArtifactValidity.valid,
    );
    expect(
      validateProbe(_json([_cover], format: 'mp3'), expectation),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_aac], format: 'mp3'), expectation),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(_json([_mp3, _moving], format: 'mp3'), expectation),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(
        _json([
          {..._mp3, 'bit_rate': '128000'},
        ], format: 'mp3'),
        expectation,
      ),
      ArtifactValidity.invalid,
    );
    expect(
      validateProbe(
        _json([
          {..._mp3, 'bit_rate': 'N/A'},
        ], format: 'mp3'),
        expectation,
      ),
      ArtifactValidity.unknown,
    );
  });

  test(
    'inspeção com bytes locais distingue ausência, arquivo vazio, identidade e substituição de mesmo tamanho',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'mediaflow-identity-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File.fromUri(directory.uri.resolve('synthetic.mp4'));
      final path = WindowsPath.parse(file.path);
      final runner = FakeProcessRunner(
        (_) => ProcessReport(
          ProcessOutcome.exited,
          exitCode: 0,
          stdout: _json([_moving, _aac]),
        ),
      );
      final validation = LocalMediaValidation(
        _Settings(),
        EngineManager(runner, _Engines()),
        runner,
      );
      PlannedHistory record({
        ArtifactStamp? stamp,
        bool ambiguous = false,
        int height = 720,
      }) => (
        videoId: 'video',
        outputIdentity: 'mp4',
        destination: WindowsPath.parse(directory.path),
        destinationKey: directory.path.toLowerCase(),
        bytes: 5,
        height: height,
        bitrate: null,
        artifact: path,
        format: 'mp4',
        sha256: stamp?.sha256,
        physicalKey: stamp?.physicalKey,
        ambiguous: ambiguous,
        expectation: MediaExpectation(format: 'mp4', height: height, bytes: 5),
      );
      expect(await validation.verify(record()), ArtifactValidity.missing);
      await file.writeAsBytes([]);
      expect(await validation.verify(record()), ArtifactValidity.invalid);
      await file.writeAsString('first');
      final stamp = (await observeArtifact(path))!;
      expect(await validation.verify(record()), ArtifactValidity.unknown);
      expect(
        await validation.verify(record(stamp: stamp)),
        ArtifactValidity.valid,
      );
      expect(
        await validation.verify(record(stamp: stamp, ambiguous: true)),
        ArtifactValidity.unknown,
      );
      expect(
        await validation.verify(record(stamp: stamp, height: 480)),
        ArtifactValidity.invalid,
      );
      expect(
        runner.requests.last.arguments,
        contains(
          'format=format_name,duration,size:format_tags=major_brand:stream=codec_type,codec_name,width,height,bit_rate,duration:stream_disposition=attached_pic',
        ),
      );
      final date = await file.lastModified();
      await file.writeAsString('other');
      await file.setLastModified(date);
      expect(
        await validation.verify(record(stamp: stamp)),
        ArtifactValidity.unknown,
      );
      expect((await observeArtifact(path))!.physicalKey, stamp.physicalKey);
      final next = File.fromUri(directory.uri.resolve('replacement.mp4'));
      await next.writeAsString('first');
      await file.rename(File.fromUri(directory.uri.resolve('before.mp4')).path);
      await next.rename(file.path);
      expect(
        await validation.verify(record(stamp: stamp)),
        ArtifactValidity.unknown,
      );
      expect((await observeArtifact(path))!.sha256, stamp.sha256);
    },
    skip: !Platform.isWindows,
  );
}
