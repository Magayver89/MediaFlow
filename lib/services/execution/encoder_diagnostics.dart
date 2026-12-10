import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/execution/execution.dart';
import '../catalog/local_media_validation.dart';
import '../catalog/windows_planning_paths.dart';
import '../process/process_runner.dart';
import 'encoder_selection.dart';
import 'external_media.dart';

typedef GraphicsInventory =
    Future<List<GraphicsAdapter>?> Function(ProcessCancellation);

final class EncoderDiagnostics {
  EncoderDiagnostics(this._runner, {this._inventory});
  final ProcessRunner _runner;
  final GraphicsInventory? _inventory;
  final _tested =
      <
        (String, String, String, PerformanceProfile, int, int),
        ({List<EncoderProbe> encoders, DateTime expires})
      >{};

  Future<List<EncoderProbe>> forConversion(
    WindowsPath ffmpeg,
    WindowsPath ffprobe,
    ProcessCancellation signal, {
    required PerformanceProfile profile,
    required int width,
    required int height,
  }) async {
    if (signal.isCancelled) {
      throw const ExecutionFailure(ExecutionIssue.cancelled);
    }
    Future<String> fingerprint(WindowsPath engine) async {
      final data = await File(engine.value).stat();
      final identity = await physicalFileIdentity(engine);
      return '${engine.identity}:$identity:${data.size}:${data.modified.microsecondsSinceEpoch}';
    }

    final inventory = await (_inventory ?? _windowsInventory)(signal);
    final adapters =
        inventory == null ||
            inventory.any((gpu) => gpu.driver == null || gpu.hardwareId == null)
        ? null
        : jsonEncode([
            for (final gpu in inventory)
              [gpu.vendor, gpu.model, gpu.driver, gpu.hardwareId],
          ]);
    final key = (
      await fingerprint(ffmpeg),
      await fingerprint(ffprobe),
      adapters ?? '',
      profile,
      width,
      height,
    );
    final cached = _tested[key];
    if (adapters != null &&
        cached != null &&
        cached.expires.isAfter(DateTime.now())) {
      return cached.encoders;
    }
    final report = await _inspect(
      ffmpeg,
      ffprobe,
      signal,
      inventory,
      profile: profile,
      width: width,
      height: height,
      includeCpu: false,
    );
    if (adapters != null &&
        !report.encoders.any((probe) => probe.status == EncoderStatus.failed)) {
      if (_tested.length >= 12) _tested.remove(_tested.keys.first);
      _tested[key] = (
        encoders: report.encoders,
        expires: DateTime.now().add(const Duration(minutes: 10)),
      );
    }
    return report.encoders;
  }

  Future<List<GraphicsAdapter>?> _windowsInventory(
    ProcessCancellation signal,
  ) async {
    final windows = Platform.environment['SystemRoot'];
    if (windows == null) return null;
    final powershell = WindowsPath.parse(
      p.windows.join(
        windows,
        'System32',
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe',
      ),
      localOnly: true,
    );
    final result = await _run(powershell, const [
      '-NoLogo',
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r"[Console]::OutputEncoding=[Text.UTF8Encoding]::new(); @(Get-CimInstance Win32_VideoController | Select-Object Name,DriverVersion,PNPDeviceID) | ConvertTo-Json -Compress",
    ], signal);
    if (result.exitCode != 0 || result.truncated) return null;
    try {
      final raw = jsonDecode(result.stdout);
      return [
        for (final entry in (raw is List ? raw : [raw]).whereType<Map>())
          if (entry['Name'] case final String model when model.isNotEmpty)
            _adapter(
              model,
              entry['DriverVersion']?.toString(),
              entry['PNPDeviceID']?.toString(),
            ),
      ];
    } on FormatException {
      return null;
    }
  }

  Future<EncoderReport> inspect(
    WindowsPath ffmpeg,
    WindowsPath ffprobe,
    ProcessCancellation signal, {
    PerformanceProfile profile = PerformanceProfile.balanced,
    int width = 1280,
    int height = 720,
    bool includeCpu = true,
  }) async => _inspect(
    ffmpeg,
    ffprobe,
    signal,
    await (_inventory ?? _windowsInventory)(signal),
    profile: profile,
    width: width,
    height: height,
    includeCpu: includeCpu,
  );

  Future<EncoderReport> _inspect(
    WindowsPath ffmpeg,
    WindowsPath ffprobe,
    ProcessCancellation signal,
    List<GraphicsAdapter>? inventory, {
    required PerformanceProfile profile,
    required int width,
    required int height,
    required bool includeCpu,
  }) async {
    final listed = await _run(ffmpeg, ['-hide_banner', '-encoders'], signal);
    final adapters = inventory ?? const <GraphicsAdapter>[];
    final folder = await Directory.systemTemp.createTemp('mediaflow-encoders-');
    try {
      final results = <EncoderProbe>[];
      List<(int, String, String)>? direct3d;
      for (final encoder in [
        VideoEncoder.nvenc,
        VideoEncoder.qsv,
        VideoEncoder.amf,
        if (includeCpu) VideoEncoder.cpu,
      ]) {
        final base = EncoderCandidate(encoder);
        void report(EncoderStatus status, String detail) => results.add((
          candidate: base,
          status: status,
          detail: detail,
          elapsedMs: null,
        ));
        if (listed.exitCode != 0 || listed.truncated) {
          report(
            EncoderStatus.failed,
            'Não foi possível ler os encoders do FFmpeg.',
          );
          continue;
        }
        if (!RegExp(
          '^\\s*V\\S*\\s+${base.codec}\\s',
          multiLine: true,
        ).hasMatch(listed.stdout)) {
          report(
            EncoderStatus.excluded,
            'O FFmpeg configurado não lista ${base.codec}.',
          );
          continue;
        }
        final matching = adapters
            .where((gpu) => gpu.vendor == encoder.vendor)
            .toList();
        if (base.hardware && inventory != null && matching.isEmpty) {
          report(
            EncoderStatus.unsupported,
            'Nenhuma GPU desse fabricante foi identificada.',
          );
          continue;
        }
        List<EncoderCandidate> candidates = [base];
        if (encoder == VideoEncoder.nvenc && matching.length > 1) {
          final query = await _run(ffmpeg, [
            '-hide_banner',
            '-loglevel',
            'info',
            '-f',
            'lavfi',
            '-i',
            'color=s=320x240',
            '-frames:v',
            '1',
            '-c:v',
            base.codec,
            '-gpu',
            'list',
            '-f',
            'null',
            '-',
          ], signal);
          candidates = [
            for (final match in RegExp(
              r'GPU #(\d+):\s*([^\r\n(]+)',
              caseSensitive: false,
            ).allMatches(query.stderr).take(8))
              EncoderCandidate(
                encoder,
                index: int.parse(match[1]!),
                device: 'cuda:${match[1]}:${match[2]!.trim()}',
                label: '${match[2]!.trim()} · CUDA ${match[1]}',
              ),
          ];
          if (candidates.isEmpty) {
            report(
              hardwareDriverError(query.stderr)
                  ? EncoderStatus.driver
                  : EncoderStatus.failed,
              'O FFmpeg não enumerou dispositivos NVENC utilizáveis.',
            );
            continue;
          }
        } else if (encoder == VideoEncoder.qsv || encoder == VideoEncoder.amf) {
          direct3d ??= await _direct3d(ffmpeg, signal);
          candidates = [
            for (final (index, vendor, model) in direct3d)
              if (vendor == encoder.vendor)
                EncoderCandidate(
                  encoder,
                  index: index,
                  device: 'd3d11:$index:$model',
                  label: '$model · adaptador $index',
                ),
          ];
          if (candidates.isEmpty && matching.length > 1) {
            report(
              EncoderStatus.unsupported,
              'O FFmpeg não identificou os dispositivos separadamente.',
            );
            continue;
          }
          if (candidates.isEmpty) candidates = [base];
        }
        if (candidates.length == 1 &&
            candidates.single.label == null &&
            matching.length == 1) {
          final gpu = matching.single;
          candidates = [
            EncoderCandidate(encoder, device: null, label: gpu.model),
          ];
        }
        for (final candidate in candidates) {
          final status = await _probe(
            ffmpeg,
            ffprobe,
            candidate,
            profile,
            folder,
            results.length,
            width,
            height,
            signal,
          );
          results.add(status);
        }
      }
      return (
        adapters: adapters,
        encoders: results,
        inventoryAvailable: inventory != null,
      );
    } finally {
      // Só arquivos criados no diretório exclusivo da sonda são candidatos à limpeza.
      for (final file in folder.listSync(followLinks: false)) {
        if (file is File &&
            RegExp(r'^probe-\d+\.mp4$').hasMatch(p.basename(file.path))) {
          await file.delete();
        }
      }
      await folder.delete();
    }
  }

  Future<List<(int, String, String)>> _direct3d(
    WindowsPath ffmpeg,
    ProcessCancellation signal,
  ) async {
    final devices = <(int, String, String)>[];
    for (var index = 0; index < 8; index++) {
      final output = await _run(ffmpeg, [
        '-hide_banner',
        '-loglevel',
        'verbose',
        '-init_hw_device',
        'd3d11va=mf:$index',
        '-f',
        'lavfi',
        '-i',
        'color=s=64x64',
        '-frames:v',
        '1',
        '-f',
        'null',
        '-',
      ], signal);
      final device = RegExp(
        r'Using device ([\da-f]{4}):[\da-f]{4} \((.*)\)\.',
        caseSensitive: false,
      ).firstMatch(output.stderr);
      if (device == null) break;
      devices.add((index, device[1]!.toLowerCase(), device[2]!));
    }
    return devices;
  }

  Future<EncoderProbe> _probe(
    WindowsPath ffmpeg,
    WindowsPath ffprobe,
    EncoderCandidate candidate,
    PerformanceProfile profile,
    Directory folder,
    int number,
    int width,
    int height,
    ProcessCancellation signal,
  ) async {
    final file = WindowsPath.parse(
      p.windows.join(folder.path, 'probe-$number.mp4'),
      localOnly: true,
    );
    final watch = Stopwatch()..start();
    final tested = await _run(ffmpeg, [
      '-nostdin',
      '-n',
      '-hide_banner',
      '-loglevel',
      'error',
      ...candidate.inputOptions,
      '-f',
      'lavfi',
      '-i',
      'testsrc2=s=${width}x$height:r=30',
      '-frames:v',
      '24',
      '-an',
      ...candidate.options(profile),
      '-f',
      'mp4',
      file.value,
    ], signal);
    watch.stop();
    EncoderProbe result(EncoderStatus status, String? detail) => (
      candidate: candidate,
      status: status,
      detail: detail,
      elapsedMs: status == EncoderStatus.available
          ? watch.elapsedMilliseconds
          : null,
    );
    if (tested.exitCode != 0) {
      return result(
        hardwareDriverError(tested.stderr)
            ? EncoderStatus.driver
            : EncoderStatus.failed,
        hardwareDriverError(tested.stderr)
            ? 'O runtime ou driver exigido pelo encoder não está disponível.'
            : 'A codificação sintética falhou (${tested.outcome.name}, código ${tested.exitCode ?? 'indisponível'}).',
      );
    }
    try {
      final measured = await FfMedia(_runner).inspect(ffprobe, file, signal);
      final validity = validateProbe(
        measured.json,
        MediaExpectation(
          format: 'mp4',
          height: height,
          videoCodec: 'h264',
          audio: AudioExpectation.absent,
        ),
        diskBytes: await File(file.value).length(),
      );
      return validity == ArtifactValidity.valid &&
              measured.video?.width == width &&
              measured.video?.pixelFormat == 'yuv420p' &&
              measured.durationMs >= 750
          ? result(EncoderStatus.available, null)
          : result(
              EncoderStatus.failed,
              'O FFprobe não confirmou a saída de teste.',
            );
    } on ExecutionFailure catch (error) {
      if (error.issue == ExecutionIssue.cancelled) rethrow;
      return result(
        EncoderStatus.failed,
        'O FFprobe não conseguiu abrir a saída de teste.',
      );
    } on FileSystemException {
      return result(
        EncoderStatus.failed,
        'A saída de teste não ficou disponível.',
      );
    }
  }

  Future<ProcessReport> _run(
    WindowsPath file,
    List<String> args,
    ProcessCancellation signal,
  ) async {
    if (signal.isCancelled) {
      throw const ExecutionFailure(ExecutionIssue.cancelled);
    }
    final result = await _runner.run(
      ProcessRequest(
        executable: file,
        workingDirectory: WindowsPath.parse(
          p.windows.dirname(file.value),
          localOnly: true,
        ),
        arguments: args,
        timeout: const Duration(seconds: 20),
        outputLimit: 128 * 1024,
      ),
      cancellation: signal,
    );
    if (result.outcome == ProcessOutcome.cancelled || signal.isCancelled) {
      throw const ExecutionFailure(ExecutionIssue.cancelled);
    }
    return result;
  }
}

GraphicsAdapter _adapter(String model, String? driver, String? hardwareId) {
  final id = RegExp(
    r'VEN_([0-9a-f]{4})&DEV_([0-9a-f]{4})',
    caseSensitive: false,
  ).firstMatch(hardwareId ?? '');
  final vendor = id?[1]?.toLowerCase() ?? '';
  final lower = model.toLowerCase();
  final kind =
      RegExp(
        r'geforce|radeon rx [4-9]\d{2,3}|intel.*arc [ab]\d{3}',
      ).hasMatch(lower)
      ? 'Dedicada'
      : RegExp(r'intel.*(iris|uhd|hd graphics)').hasMatch(lower)
      ? 'Integrada'
      : null;
  return (
    model: model,
    driver: driver,
    vendor: vendor,
    kind: kind,
    pciModel: id?[2]?.toLowerCase(),
    hardwareId: hardwareId,
  );
}
