import 'dart:io';
import 'dart:math' as math;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/execution/execution.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../domain/persistence/job_repository.dart';
import '../catalog/artifact_observation.dart';
import '../catalog/local_media_validation.dart';
import '../engines/engine_manager.dart';
import '../process/process_runner.dart';
import 'external_media.dart';
import 'source_selection.dart';
import 'windows_publication.dart';

abstract interface class ExecutionService {
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
  });
}

final class ExecutionPipeline implements ExecutionService {
  const ExecutionPipeline(
    this._jobs,
    this._settings,
    this._engines,
    this._runner,
    this._lockPath,
  );
  final ExecutionRepository _jobs;
  final InfrastructureSettingsRepository _settings;
  final EngineManager _engines;
  final ProcessRunner _runner;
  final String _lockPath;

  @override
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
  }) async {
    final lock = await File(_lockPath).open(mode: FileMode.append);
    try {
      try {
        await lock.lock(FileLock.exclusive, 0, 1);
      } on FileSystemException {
        throw const ExecutionFailure(ExecutionIssue.busy);
      }
      final results = <ExecutionResult>[];
      for (final jobId in jobs.toSet()) {
        if (cancellation.isCancelled) break;
        final result = await _execute(
          jobId,
          cancellation,
          keepOriginal,
          onProgress,
          onChange,
        );
        results.add(result);
        onChange();
        if (result.issue?.stopsBatch == true) break;
      }
      return results;
    } finally {
      await lock.close();
    }
  }

  Future<ExecutionResult> _execute(
    int id,
    ProcessCancellation signal,
    bool keepOriginal,
    void Function(ExecutionProgress) publish,
    void Function() onChange,
  ) async {
    final claimed = await _database(() => _jobs.claim(id));
    if (claimed == null) {
      return (
        stage: ExecutionStage.blocked,
        issue: ExecutionIssue.unavailableTask,
      );
    }
    final plan = claimed.plan;
    final attempt = claimed.attempt;
    WindowsStage? workspace;
    var hasIntent = false;
    var completed = false;
    final warnings = <String>[];
    final owned = <WindowsPath, ArtifactStamp>{};
    var active = ExecutionStage.querying;
    final clock = Stopwatch()..start();
    var lastTick = -250;
    void ticks([MediaCounters? counts, bool force = false]) {
      final now = clock.elapsedMilliseconds;
      if (!force && now - lastTick < 250) return;
      lastTick = now;
      final fraction = counts?.fraction;
      publish((
        jobId: id,
        stage: active,
        bytes: counts?.bytes,
        total: counts?.total,
        speed: counts?.speed,
        secondsRemaining: counts?.eta,
        fraction: fraction?.isFinite == true ? fraction!.clamp(0.0, .99) : null,
      ));
    }

    Future<void> phase(ExecutionStage stage) async {
      _cancelled(signal);
      await _database(
        () =>
            _jobs.phase(id, attempt, stage, staging: workspace?.directory.path),
      );
      active = stage;
      ticks(null, true);
    }

    WindowsPath path(String name) => workspace!.file(name);

    Future<void> remember(WindowsPath file) async {
      if (keepOriginal) return;
      try {
        owned[file] = requireArtifactStamp(await observeArtifact(file));
      } on Exception {
        // Se a identidade não puder ser registrada, a limpeza deixa o arquivo em paz.
      }
    }

    try {
      ticks(null, true);
      onChange();
      if (plan.profile.format == 'mp3' &&
          !supportedMp3Bitrates.contains(plan.profile.bitrate)) {
        throw const ExecutionFailure(ExecutionIssue.unsupportedBitrate);
      }
      final engines = await ExecutionEngines.resolve(
        _engines,
        await _settings.load(),
        reuse: plan.reuseSource != null,
      );
      final media = FfMedia(_runner);
      workspace = await const WindowsPublication().createStage(plan);
      await phase(ExecutionStage.querying);
      await workspace.checkTarget();
      await _database(
        () => _jobs.assertReservation(
          plan,
          attempt,
          plan.replacement?.physicalKey,
        ),
      );
      final WindowsPath staged;
      final MediaExpectation expected;
      if (plan.reuseSource case final origin?) {
        staged = path('copia.${plan.profile.format}');
        await workspace.checkCapacity(
          plan.reuseObservation!.bytes + (16 << 20),
        );
        _cancelled(signal);
        await workspace.copyVerified(origin, plan.reuseObservation!, staged);
        await phase(ExecutionStage.validating);
        final read = await media.inspect(engines.ffprobe, staged, signal);
        final height = read.video?.height;
        if (plan.profile.format == 'mp4' &&
            (height == null || height > _cap(plan.profile))) {
          throw const ExecutionFailure(ExecutionIssue.reuse);
        }
        expected = MediaExpectation(
          format: plan.profile.format,
          height: height,
          durationMs: read.durationMs,
          bitrateKbps: plan.profile.bitrate,
          videoCodec: height == null ? null : 'h264',
          audioCodec: read.audio == null
              ? null
              : plan.profile.format == 'mp3'
              ? 'mp3'
              : 'aac',
          audio: read.audio == null
              ? AudioExpectation.absent
              : AudioExpectation.required,
        );
      } else {
        final yt = YtDlpTransfer(_runner);
        final catalog = await yt.query(engines, plan, signal);
        final selection = chooseSource(plan.profile, catalog.formats);
        if (selection.warning != null) warnings.add(selection.warning!);
        final bytes =
            (selection.primary.bytes ?? (24 << 20)) +
            (selection.audio?.bytes ?? 0);
        await workspace.checkCapacity(bytes * 4 + (32 << 20));
        await phase(ExecutionStage.downloading);
        final primaryFile = path('origem.input');
        final companionFile = selection.audio == null
            ? null
            : path('faixa.input');
        await yt.download(
          engines,
          plan,
          selection.primary,
          primaryFile,
          signal,
          ticks,
        );
        await remember(primaryFile);
        if (companionFile != null) {
          await yt.download(
            engines,
            plan,
            selection.audio!,
            companionFile,
            signal,
            ticks,
          );
          await remember(companionFile);
        }
        final original = await media.inspect(
          engines.ffprobe,
          primaryFile,
          signal,
        );
        final companion = companionFile == null
            ? null
            : await media.inspect(engines.ffprobe, companionFile, signal);
        final audio = companionFile == null ? original.audio : companion?.audio;
        final onlyAudio = plan.profile.format == 'mp3';
        if (onlyAudio
            ? audio == null || original.video != null
            : original.video?.height != selection.primary.height ||
                  original.video == null ||
                  selection.hasAudio != (audio != null) ||
                  (companionFile != null && companion?.audio == null)) {
          throw const ExecutionFailure(ExecutionIssue.validation);
        }
        if (companion != null &&
                !_durationCompatible(
                  original.durationMs,
                  companion.durationMs,
                ) ||
            catalog.durationMs != null &&
                !_durationCompatible(
                  original.durationMs,
                  catalog.durationMs!,
                )) {
          throw const ExecutionFailure(ExecutionIssue.validation);
        }
        if (companionFile != null) {
          await phase(ExecutionStage.merging);
        } else {
          await phase(ExecutionStage.converting);
        }
        final converted = path('midia.${plan.profile.format}');
        await media.convert(
          engines.ffmpeg!,
          plan,
          primaryFile,
          original,
          companionFile,
          companion,
          converted,
          signal,
          ticks,
        );
        expected = MediaExpectation(
          format: plan.profile.format,
          height: onlyAudio ? null : original.video?.height,
          bitrateKbps: onlyAudio ? plan.profile.bitrate : null,
          durationMs: original.durationMs,
          videoCodec: onlyAudio ? null : 'h264',
          audioCodec: audio == null
              ? null
              : onlyAudio
              ? 'mp3'
              : 'aac',
          audio: audio == null
              ? AudioExpectation.absent
              : AudioExpectation.required,
        );
        await phase(ExecutionStage.validating);
        final base = await _validate(
          media,
          engines.ffprobe,
          converted,
          expected,
          signal,
        );
        if (!keepOriginal) owned[converted] = base.$2;
        staged = await _decorate(
          converted,
          plan,
          catalog.metadata,
          media,
          engines,
          path,
          remember,
          expected,
          signal,
          warnings,
        );
      }
      final finalMedia = await _validate(
        media,
        engines.ffprobe,
        staged,
        expected,
        signal,
      );
      final finalExpectation = MediaExpectation(
        format: expected.format,
        bytes: finalMedia.$2.bytes,
        height: expected.height,
        bitrateKbps: expected.bitrateKbps,
        durationMs: finalMedia.$1.durationMs,
        videoCodec: finalMedia.$1.video?.codec,
        audioCodec: finalMedia.$1.audio?.codec,
        audio: expected.audio,
      );
      if (plan.subtitlesPending) {
        warnings.add(
          'As preferências de legenda foram preservadas para a P05.',
        );
      }
      _cancelled(signal);
      await workspace.publish(
        staged,
        finalMedia.$2,
        finalExpectation,
        prepare: (intent) async {
          _cancelled(signal);
          await _database(() => _jobs.prepare(plan, attempt, intent));
          hasIntent = true;
          active = ExecutionStage.publishing;
          ticks(null, true);
        },
        complete: (intent) => _jobs.complete(plan, attempt, intent, warnings),
      );
      completed = true;
      active = ExecutionStage.done;
      ticks(null, true);
      return (stage: ExecutionStage.done, issue: null);
    } on ExecutionFailure catch (error) {
      return _finish(id, attempt, error, hasIntent);
    } on FileSystemException catch (error) {
      return _finish(
        id,
        attempt,
        ExecutionFailure(switch (error.osError?.errorCode) {
          5 || 32 || 33 => ExecutionIssue.permission,
          39 || 112 => ExecutionIssue.diskFull,
          80 || 183 => ExecutionIssue.conflict,
          _ => ExecutionIssue.io,
        }),
        hasIntent,
      );
    } catch (_) {
      return _finish(
        id,
        attempt,
        const ExecutionFailure(ExecutionIssue.io),
        hasIntent,
      );
    } finally {
      // A área fica intacta qualquer que seja a falha. Backups autorizados
      // também ficam disponíveis após uma publicação bem-sucedida.
      if (completed && !keepOriginal && workspace != null) {
        for (final candidate in owned.entries) {
          try {
            await workspace.removeOwned(candidate.key, candidate.value);
          } on Exception {
            // A tarefa já foi confirmada. Um arquivo sem identidade verificável fica preservado.
          }
        }
      }
      workspace?.close();
    }
  }

  Future<ExecutionResult> _finish(
    int id,
    int attempt,
    ExecutionFailure error,
    bool hasIntent,
  ) async {
    final issue = error.issue;
    try {
      await _jobs.finish(
        id,
        attempt,
        issue,
        detail: error.detail,
        uncertain:
            issue == ExecutionIssue.uncertain ||
            (hasIntent && issue == ExecutionIssue.database),
      );
    } catch (_) {
      return (stage: ExecutionStage.blocked, issue: ExecutionIssue.database);
    }
    return (
      stage: issue == ExecutionIssue.cancelled
          ? ExecutionStage.cancelled
          : issue.blocks
          ? ExecutionStage.blocked
          : ExecutionStage.failed,
      issue: issue,
    );
  }
}

Future<WindowsPath> _decorate(
  WindowsPath input,
  ExecutionPlan plan,
  MediaMetadata metadata,
  FfMedia media,
  ExecutionEngines engines,
  WindowsPath Function(String) path,
  Future<void> Function(WindowsPath) remember,
  MediaExpectation expected,
  ProcessCancellation signal,
  List<String> warnings,
) async {
  WindowsPath? cover;
  if (metadata.cover case final uri?) {
    final target = path('capa.input');
    if (await const CoverSource().fetch(uri, target, signal)) {
      cover = target;
      await remember(target);
    } else {
      warnings.add('A miniatura não pôde ser incorporada.');
    }
  }
  _cancelled(signal);
  final decorated = path('identificada.${plan.profile.format}');
  try {
    await media.decorate(
      engines.ffmpeg!,
      plan,
      input,
      cover,
      metadata,
      decorated,
      signal,
      expected.durationMs!,
    );
    await _validate(media, engines.ffprobe, decorated, expected, signal);
    return decorated;
  } on ExecutionFailure catch (error) {
    if (error.issue == ExecutionIssue.cancelled) rethrow;
    warnings.add(
      'Os metadados ou a capa não puderam ser gravados. A mídia validada foi preservada.',
    );
    return input;
  }
}

Future<(ProbedMedia, ArtifactStamp)> _validate(
  FfMedia tool,
  WindowsPath ffprobe,
  WindowsPath file,
  MediaExpectation expected,
  ProcessCancellation signal,
) async {
  final before = requireArtifactStamp(await observeArtifact(file));
  final probed = await tool.inspect(ffprobe, file, signal);
  final after = requireArtifactStamp(await observeArtifact(file));
  if (before != after ||
      validateProbe(probed.json, expected, diskBytes: after.bytes) !=
          ArtifactValidity.valid) {
    throw const ExecutionFailure(ExecutionIssue.validation);
  }
  return (probed, after);
}

Future<T> _database<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on ExecutionFailure {
    rethrow;
  } catch (_) {
    throw const ExecutionFailure(ExecutionIssue.database);
  }
}

void _cancelled(ProcessCancellation signal) {
  if (signal.isCancelled) {
    throw const ExecutionFailure(ExecutionIssue.cancelled);
  }
}

bool _durationCompatible(int a, int b) =>
    (a - b).abs() <= math.max(1000, a * .02);
int _cap(OutputProfile profile) => switch (profile.quality) {
  VideoQuality.low => 480,
  VideoQuality.medium => 720,
  VideoQuality.high => 1080,
  _ => 100000,
};
