import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/native_output.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/subtitle_repository.dart';
import '../../domain/execution/execution.dart';
import '../../domain/execution/authorized_queue.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/execution/queue_limits.dart';
import '../../domain/execution/partial_transfer.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../../domain/persistence/job_repository.dart';
import '../catalog/local_media_validation.dart';
import '../engines/engine_manager.dart';
import '../infrastructure/youtube_access.dart';
import '../process/process_runner.dart';
import 'batch_scheduler.dart';
import 'media_publication_recovery.dart';
import 'external_media.dart';
import 'encoder_diagnostics.dart';
import 'encoder_selection.dart';
import 'source_selection.dart';
import 'subtitle_service.dart';
import 'verified_partial_transfer.dart';
import 'windows_publication.dart';

abstract interface class ExecutionService {
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
  });
}

abstract interface class ResumableExecutionService implements ExecutionService {
  Future<List<AuthorizedBatch>> pendingBatches();
  Future<List<ExecutionResult>> resume(
    int batchId,
    ProcessCancellation cancellation, {
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
  });
}

abstract interface class ControlledExecutionService
    implements ResumableExecutionService {
  Future<bool> recover();
  Future<QueueOverview?> overview({int? id});
  Future<List<QueueGroup>> latestGroups();
  Future<int?> releaseItem(int job);
  Future<void> cancelPending(int job);

  @override
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
    BatchControl? control,
  });

  @override
  Future<List<ExecutionResult>> resume(
    int batchId,
    ProcessCancellation cancellation, {
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    BatchControl? control,
    Set<int>? only,
  });
}

final class ExecutionPipeline implements ControlledExecutionService {
  const ExecutionPipeline(
    this._jobs,
    this._settings,
    this._engines,
    this._runner,
    this._lockPath, {
    this.publication = const WindowsPublication(),
    this.encoderDiagnostics,
    this.loadConversion,
    this.loadLimits,
    this.queue,
    this.subtitles,
    this.access,
    this.recoverUpdates,
    this.updatePending,
    this.partialTransfer = const HttpVerifiedPartialTransfer(),
  });
  final ExecutionRepository _jobs;
  final InfrastructureSettingsRepository _settings;
  final EngineManager _engines;
  final ProcessRunner _runner;
  final String _lockPath;
  final WindowsPublication publication;
  final EncoderDiagnostics? encoderDiagnostics;
  final Future<ConversionPreferences> Function()? loadConversion;
  final Future<QueueLimits> Function()? loadLimits;
  final AuthorizedQueue? queue;
  final SubtitleService? subtitles;
  final YoutubeAccess? access;
  final Future<void> Function()? recoverUpdates;
  final Future<bool> Function()? updatePending;
  final VerifiedPartialTransfer partialTransfer;

  @override
  Future<List<AuthorizedBatch>> pendingBatches() async =>
      await queue?.pendingBatches() ?? [];

  @override
  Future<QueueOverview?> overview({int? id}) async => queue?.overview(id: id);

  @override
  Future<List<QueueGroup>> latestGroups() async =>
      await queue?.latestGroups() ?? [];

  @override
  Future<bool> recover() async {
    if (queue == null) return true;
    RandomAccessFile? lock;
    try {
      lock = await _acquire();
      await recoverUpdates?.call();
      await _recoverHeld();
      return true;
    } on ExecutionFailure catch (error) {
      if (error.issue != ExecutionIssue.busy) rethrow;
      return false;
    } finally {
      await lock?.close();
    }
  }

  Future<void> _recoverHeld() async {
    final store = queue;
    if (store == null) return;
    await _database(() async {
      await MediaPublicationRecovery(
        store,
        _jobs,
        _settings,
        _engines,
        _runner,
        publication,
      ).recoverWhileHeld();
      await subtitles?.recoverWhileHeld();
    });
  }

  Future<void> _checkPublicationsWhileHeld(AuthorizedQueue store) async {
    await _recoverHeld();
    await _database(store.assertPublicationsSettled);
  }

  /// A consulta de formatos disparada por Iniciar faz parte da tentativa de
  /// despacho. Mantém a trava até a consulta terminar.
  Future<T> prepareDispatch<T>(Future<T> Function() prepare) async {
    final store = queue;
    if (store == null) return prepare();
    final lock = await _acquire();
    try {
      await _checkPublicationsWhileHeld(store);
      return await prepare();
    } finally {
      await lock.close();
    }
  }

  @override
  Future<int?> releaseItem(int job) async {
    final store = queue;
    if (store == null) return null;
    final lock = await _acquire();
    try {
      await _checkPublicationsWhileHeld(store);
      return await _database(() => store.releaseItem(job));
    } finally {
      await lock.close();
    }
  }

  @override
  Future<void> cancelPending(int job) async {
    final store = queue;
    if (store == null) return;
    final lock = await _acquire();
    try {
      await _database(() => store.cancelPending(job));
    } finally {
      await lock.close();
    }
  }

  Future<RandomAccessFile> _acquire() async {
    RandomAccessFile? lock;
    try {
      lock = await File(_lockPath).open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive, 0, 1);
      if (await updatePending?.call() == true) {
        throw const ExecutionFailure(ExecutionIssue.busy);
      }
      return lock;
    } on FileSystemException {
      await lock?.close();
      throw const ExecutionFailure(ExecutionIssue.busy);
    } catch (_) {
      await lock?.close();
      rethrow;
    }
  }

  @override
  Future<List<ExecutionResult>> resume(
    int batchId,
    ProcessCancellation cancellation, {
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    BatchControl? control,
    Set<int>? only,
  }) => _run(
    [],
    cancellation,
    keepOriginal: false,
    onProgress: onProgress,
    onChange: onChange,
    batchId: batchId,
    control: control,
    only: only,
  );

  @override
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
    BatchControl? control,
  }) => _run(
    jobs,
    cancellation,
    keepOriginal: keepOriginal,
    onProgress: onProgress,
    onChange: onChange,
    retryAttempt: retryAttempt,
    control: control,
  );

  Future<List<ExecutionResult>> _run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
    int? batchId,
    BatchControl? control,
    Set<int>? only,
  }) async {
    if (retryAttempt != null && jobs.length != 1) {
      throw const ExecutionFailure(ExecutionIssue.unavailableTask);
    }
    RandomAccessFile? lock;
    AuthorizedBatch? authorized;
    ExecutionIssue? stop;
    final store = queue;
    final readPreferences = loadConversion;
    ConversionPreferences? batchConversion;
    QueueLimits effective = const QueueLimits();
    final readLimits = loadLimits;
    try {
      if (batchId == null) {
        batchConversion = readPreferences == null
            ? null
            : await _database(readPreferences);
        if (store != null && retryAttempt == null && jobs.isNotEmpty) {
          final configured = readLimits == null
              ? const QueueLimits()
              : await _database(readLimits);
          effective = configured.effective(
            cpuOnly: batchConversion?.encoder == VideoEncoder.cpu,
            logicalProcessors: Platform.numberOfProcessors,
          );
          authorized = await _database(
            () => store.authorize(
              jobs,
              keepOriginal,
              batchConversion ?? const ConversionPreferences(),
              configured: configured,
              effective: effective,
            ),
          );
        }
      }
      lock = await _acquire();
      if (store != null) {
        await _checkPublicationsWhileHeld(store);
      }
      final results = <ExecutionResult>[];
      final diagnostics = encoderDiagnostics ?? EncoderDiagnostics(_runner);
      if (batchId != null) {
        authorized = (await _database(
          pendingBatches,
        )).where((batch) => batch.id == batchId).firstOrNull;
        if (authorized == null) {
          throw const ExecutionFailure(ExecutionIssue.unavailableTask);
        }
      }
      final batch = authorized;
      final AccessSession? session;
      try {
        session = retryAttempt == null
            ? await access?.session(batch: batch?.id)
            : null;
        if (session != null && session.mode == AccessMode.firefox) {
          await session.verify();
        }
      } on AccessFailure catch (error) {
        throw ExecutionFailure(
          error.problem == AccessProblem.changed
              ? ExecutionIssue.accessSourceChanged
              : ExecutionIssue.authentication,
          error.problem.label,
        );
      }
      if (batch != null) {
        await _database(() => store!.begin(batch.id));
        jobs = batch.pending
            .where((job) => only == null || only.contains(job))
            .toList();
        if (jobs.isEmpty) {
          throw const ExecutionFailure(ExecutionIssue.unavailableTask);
        }
        keepOriginal = batch.keepOriginal;
        batchConversion = batch.conversion;
        effective = (await _database(
          () => store!.overview(id: batch.id),
        ))!.effective;
        control?.batchId = batch.id;
        onChange();
      }
      if (control != null || readLimits != null) {
        final controls = control ?? BatchControl();
        final disconnect = cancellation.listen(controls.stop);
        final scheduler = BatchScheduler(
          effective,
          controls,
          (worker) async {
            Future<void> checkProvider() async {
              if (worker.dispatchBlocked) {
                throw const ExecutionFailure(ExecutionIssue.cancelled);
              }
              if (store != null &&
                  await _database(store.providerBlockedUntil) != null) {
                worker.reportIssue(ExecutionIssue.providerLimit);
              }
              if (worker.dispatchBlocked) {
                throw const ExecutionFailure(ExecutionIssue.cancelled);
              }
              _cancelled(worker.cancellation);
            }

            try {
              final recovery =
                  retryAttempt ??
                  (batch == null
                      ? null
                      : await _database(() => store!.retrySource(worker.id)));
              while (true) {
                await checkProvider();
                final result = await _execute(
                  worker.id,
                  worker.cancellation,
                  keepOriginal,
                  onProgress,
                  onChange,
                  diagnostics,
                  retryAttempt: recovery,
                  batchConversion: batchConversion,
                  session: session,
                  worker: worker,
                  beforeProviderRequest: checkProvider,
                  onProviderLimit: batch == null
                      ? null
                      : (deadline) => _database(
                          () => store!.blockUntil(batch.id, deadline),
                        ),
                );
                if (batch == null ||
                    recovery != null ||
                    result.issue != ExecutionIssue.transient ||
                    worker.cancellation.isCancelled) {
                  return result;
                }
                final next = await _database(
                  () => store!.reserveRetry(batch.id, worker.id),
                );
                if (next == null) return result;
                if (!await _retryDelay(worker.cancellation, next)) {
                  return (
                    stage: ExecutionStage.cancelled,
                    issue: ExecutionIssue.cancelled,
                  );
                }
              }
            } on ExecutionFailure catch (error) {
              return (
                stage: error.issue == ExecutionIssue.cancelled
                    ? ExecutionStage.cancelled
                    : ExecutionStage.blocked,
                issue: error.issue,
              );
            }
          },
          (id, result, interruption) async {
            if (batch != null) {
              if (interruption == ItemCommand.pause) {
                await _database(
                  () => store!.holdItem(
                    batch.id,
                    id,
                    individual: controls.itemCommand(id) == ItemCommand.pause,
                  ),
                );
              } else {
                await _database(
                  () => store!.consumed(
                    batch.id,
                    id,
                    result.stage,
                    issue: result.issue,
                  ),
                );
              }
            }
            onProgress((
              jobId: id,
              stage: interruption == ItemCommand.pause
                  ? ExecutionStage.paused
                  : result.stage,
              bytes: null,
              total: null,
              speed: null,
              secondsRemaining: null,
              fraction: null,
              conversion: null,
            ));
            onChange();
          },
          resumeItem: batch == null
              ? null
              : (id) async {
                  await _database(() => store!.releaseItem(id));
                  onChange();
                },
          persistInterruption: batch == null
              ? null
              : (id, action) => _database(
                  () => store!.markInterruption(
                    batch.id,
                    id,
                    action == ItemCommand.cancel
                        ? QueueInterruption.cancelled
                        : controls.itemCommand(id) == ItemCommand.pause
                        ? QueueInterruption.paused
                        : QueueInterruption.interrupted,
                  ),
                ),
        );
        try {
          final completed = await scheduler.run(jobs);
          stop =
              scheduler.issue ??
              switch (controls.command) {
                BatchCommand.pause => ExecutionIssue.paused,
                BatchCommand.stop => ExecutionIssue.stopped,
                null => null,
              };
          return completed;
        } finally {
          disconnect();
        }
      }
      for (final jobId in jobs.toSet()) {
        if (cancellation.isCancelled) break;
        ExecutionResult result;
        try {
          result = await _execute(
            jobId,
            cancellation,
            keepOriginal,
            onProgress,
            onChange,
            diagnostics,
            retryAttempt: retryAttempt,
            batchConversion: batchConversion,
            session: session,
          );
        } on ExecutionFailure catch (error) {
          if (error.issue.stopsBatch) rethrow;
          result = (stage: ExecutionStage.blocked, issue: error.issue);
        }
        if (batch != null) {
          await _database(
            () => store!.consumed(
              batch.id,
              jobId,
              result.stage,
              issue: result.issue,
            ),
          );
        }
        results.add(result);
        onChange();
        if (result.issue?.stopsBatch == true) {
          stop = result.issue;
          break;
        }
      }
      if (cancellation.isCancelled) stop = ExecutionIssue.cancelled;
      return results;
    } on ExecutionFailure catch (error) {
      stop = error.issue;
      rethrow;
    } finally {
      try {
        if (authorized case final batch?) {
          await _database(() => queue!.pause(batch.id, stop));
        }
      } finally {
        await lock?.close();
      }
    }
  }

  Future<ExecutionResult> _execute(
    int id,
    ProcessCancellation signal,
    bool keepOriginal,
    void Function(ExecutionProgress) publish,
    void Function() onChange,
    EncoderDiagnostics diagnostics, {
    int? retryAttempt,
    ConversionPreferences? batchConversion,
    BatchWorker? worker,
    Future<void> Function(DateTime)? onProviderLimit,
    Future<void> Function()? beforeProviderRequest,
    AccessSession? session,
  }) async {
    final claimed = await _database(
      () => _jobs.claim(
        id,
        retryAttempt: retryAttempt,
        batchConversion: batchConversion,
      ),
    );
    if (claimed == null) {
      return (
        stage: ExecutionStage.blocked,
        issue: retryAttempt == null
            ? ExecutionIssue.unavailableTask
            : ExecutionIssue.preservedSource,
      );
    }
    final plan = claimed.plan;
    final native = plan.native;
    final captionService = subtitles;
    final output = plan.output;
    final captions = captionService != null && output?.subtitles == true;
    VideoMetadata? captionMetadata;
    PreparedSubtitle? caption;
    final attempt = claimed.attempt;
    WindowsStage? workspace;
    String? stagingIdentity;
    final stagingLog = _jobs is ExecutionStagingLog
        ? _jobs as ExecutionStagingLog
        : null;
    var hasIntent = false;
    var completed = false;
    var keepStageForSubtitle = false;
    final warnings = <String>[];
    final owned = <WindowsPath, ArtifactStamp>{};
    var processingAcquired = false;
    var active = ExecutionStage.querying;
    final clock = Stopwatch()..start();
    var lastTick = -250;
    ConversionProgress? converting;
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
        conversion: converting == null || active != ExecutionStage.converting
            ? null
            : (
                encoder: converting!.encoder,
                gpu: converting!.gpu,
                profile: converting!.profile,
                fps: counts?.fps,
                speed: counts?.realtime,
                elapsedSeconds: counts?.elapsedSeconds ?? 0,
                etaSeconds: counts?.eta,
              ),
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

    Future<void> beginProcessing() async {
      if (worker == null || processingAcquired) return;
      if (worker.processingMustWait) {
        await phase(ExecutionStage.processingQueued);
      }
      await worker.beginProcessing();
      processingAcquired = true;
      _cancelled(signal);
    }

    Future<void> reserve(WindowsStage stage, int bytes) => worker == null
        ? stage.checkCapacity(bytes)
        : worker.reserveSpace(
            stage.physicalKey.substring(0, 24),
            bytes,
            stage.checkCapacity,
          );

    WindowsPath path(String name) => workspace!.file(name);

    Future<void> remember(WindowsPath file) async {
      if (keepOriginal) return;
      try {
        owned[file] = await workspace!.withVerifiedFile(
          file,
          (stamp) async => stamp,
        );
      } on Exception {
        // Se a identidade não puder ser registrada, a limpeza deixa o arquivo em paz.
      }
    }

    Future<void> captionNote(ExecutionIssue? issue) async {
      if (!captions) return;
      try {
        await captionService.repository.note(
          videoId: plan.videoId,
          jobId: plan.id,
          artifactId: null,
          destination: plan.directory,
          options: output!,
          issue: issue,
        );
      } catch (_) {
        // Uma falha de registro opcional preserva a mídia já verificada.
      }
    }

    Future<void> loadCaption(WindowsStage stage) async {
      if (!captions) return;
      if (retryAttempt != null && session == null && access != null) {
        warnings.add(
          'Use a operação exclusiva de legenda para autorizar uma nova consulta durante o reprocessamento.',
        );
        return;
      }
      try {
        await beforeProviderRequest?.call();
        captionMetadata = await captionService.availableWhileHeld(
          plan.videoId,
          signal,
          session: session,
        );
        await beforeProviderRequest?.call();
        caption = await captionService.downloadInto(
          stage,
          captionMetadata!,
          output!,
          signal,
          session: session,
        );
        if (caption case final prepared?) {
          if (!keepOriginal) owned[prepared.file] = prepared.stamp;
        } else {
          warnings.add('Legenda indisponível para a preferência solicitada.');
          await captionNote(null);
        }
      } on ExecutionFailure catch (error) {
        if (error.issue == ExecutionIssue.cancelled) rethrow;
        if (error.issue == ExecutionIssue.rateLimit &&
            worker?.noteRateLimit(preserveLocalWork: true) == true &&
            onProviderLimit != null) {
          await onProviderLimit(DateTime.now().add(const Duration(minutes: 1)));
        }
        if ({
          ExecutionIssue.authentication,
          ExecutionIssue.accessSourceChanged,
          ExecutionIssue.sessionExpired,
          ExecutionIssue.accessDenied,
          ExecutionIssue.captcha,
          ExecutionIssue.robot,
          ExecutionIssue.providerLimit,
          ExecutionIssue.network,
        }.contains(error.issue)) {
          worker?.reportIssue(error.issue, preserveLocalWork: true);
          if (error.issue == ExecutionIssue.providerLimit &&
              onProviderLimit != null) {
            await onProviderLimit(
              error.retryNotBefore ??
                  DateTime.now().add(const Duration(minutes: 1)),
            );
          }
        }
        warnings.add('Falha na legenda. ${error.issue.label}');
        await captionNote(error.issue);
      } on FileSystemException {
        warnings.add('Falha ao gravar a legenda.');
        await captionNote(ExecutionIssue.io);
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
        offline: claimed.sources != null,
        needsFfmpeg: native == null || native.streamCopy,
      );
      final media = FfMedia(_runner);
      final stage = await publication.createStage(plan);
      workspace = stage;
      stagingIdentity = stage.physicalKey;
      await phase(ExecutionStage.querying);
      if (stagingLog != null) {
        await _database(
          () => stagingLog.recordStageIdentity(attempt, stage.physicalKey),
        );
      }
      await workspace.checkTarget();
      await _database(
        () => _jobs.assertReservation(
          plan,
          attempt,
          plan.replacement?.physicalKey,
        ),
      );
      late final (ProbedMedia, ArtifactStamp) finalMedia;
      final MediaExpectation expected;
      late final WindowsPath staged;
      if (plan.reuseSource case final origin?) {
        await loadCaption(stage);
        worker?.transferComplete();
        staged = path('copia.${native?.extension ?? plan.profile.format}');
        await reserve(stage, plan.reuseObservation!.bytes + (16 << 20));
        await beginProcessing();
        _cancelled(signal);
        final copyStamp = await stage.copyVerified(
          origin,
          plan.reuseObservation!,
          staged,
          cancellation: signal,
        );
        await phase(ExecutionStage.validating);
        final read = await stage.withVerifiedFile(
          staged,
          (_) => media.inspect(engines.ffprobe, staged, signal),
          expected: copyStamp,
        );
        final height = read.video?.height;
        if (plan.profile.format == 'mp4' &&
            (height == null || height > _cap(plan.profile))) {
          throw const ExecutionFailure(ExecutionIssue.reuse);
        }
        expected = native == null
            ? MediaExpectation(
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
              )
            : _nativeExpectation(native, read.durationMs);
        finalMedia = await _validate(
          stage,
          media,
          engines.ffprobe,
          staged,
          expected,
          signal,
          requiredStamp: copyStamp,
        );
      } else {
        final preserved = claimed.sources;
        final primaryFile = path('origem.input');
        final WindowsPath? companionFile;
        final MediaMetadata metadata;
        final SourceSelection? selection;
        final int? sourceDuration;
        ArtifactStamp? primaryCopy;
        ArtifactStamp? companionCopy;
        if (preserved == null) {
          final yt = YtDlpTransfer(_runner, session: session);
          await beforeProviderRequest?.call();
          final catalog = await yt.query(engines, plan, signal);
          if (native == null) {
            selection = chooseSource(plan.profile, catalog.formats);
          } else {
            final current = chooseNative(plan.profile.quality!, catalog.native);
            if (current == null || !native.matches(current)) {
              throw const ExecutionFailure(
                ExecutionIssue.changed,
                'Os formatos de origem mudaram. Reveja a seleção e o destino antes de autorizar novamente.',
              );
            }
            selection = (
              primary: _transferTrack(native.primary),
              audio: native.companion == null
                  ? null
                  : _transferTrack(native.companion!),
              hasAudio: native.audioCodec != null,
              warning: null,
            );
          }
          metadata = catalog.metadata;
          sourceDuration = catalog.durationMs;
          if (selection.warning != null) warnings.add(selection.warning!);
          final bytes =
              (selection.primary.bytes ?? (24 << 20)) +
              (selection.audio?.bytes ?? 0);
          await reserve(stage, bytes * 4 + (32 << 20));
          await phase(
            selection.primary.video
                ? ExecutionStage.downloadingVideo
                : ExecutionStage.downloadingAudio,
          );
          await _downloadTrack(
            yt,
            engines,
            plan,
            attempt,
            stage,
            selection.primary,
            primaryFile,
            catalog.direct[selection.primary.id],
            signal,
            ticks,
            warnings,
            beforeProviderRequest,
          );
          companionFile = selection.audio == null ? null : path('faixa.input');
          if (companionFile != null) {
            await phase(ExecutionStage.downloadingAudio);
            await _downloadTrack(
              yt,
              engines,
              plan,
              attempt,
              stage,
              selection.audio!,
              companionFile,
              catalog.direct[selection.audio!.id],
              signal,
              ticks,
              warnings,
              beforeProviderRequest,
            );
          }
          await loadCaption(stage);
          worker?.transferComplete();
        } else {
          await loadCaption(stage);
          worker?.transferComplete();
          selection = null;
          sourceDuration = preserved.primary.durationMs;
          metadata = (
            title: plan.title,
            artist: preserved.artist,
            album: preserved.album,
            year: preserved.year,
            cover: null,
          );
          final additional = preserved.companion;
          companionFile = additional == null ? null : path('faixa.input');
          await reserve(
            stage,
            (preserved.primary.stamp.bytes + (additional?.stamp.bytes ?? 0)) *
                    4 +
                (32 << 20),
          );
          await beginProcessing();
          Future<ArtifactStamp> restore(
            WindowsPath target,
            SourceTrack track,
          ) async {
            try {
              final origin = WindowsPath.parse(
                p.windows.join(
                  preserved.staging.value,
                  p.windows.basename(target.value),
                ),
                localOnly: true,
              );
              return await stage.copyVerified(
                origin,
                track.stamp,
                target,
                cancellation: signal,
                priorStage: preserved.staging,
              );
            } on ExecutionFailure catch (error) {
              if (error.issue == ExecutionIssue.cancelled ||
                  error.issue == ExecutionIssue.diskFull) {
                rethrow;
              }
              throw const ExecutionFailure(ExecutionIssue.preservedSource);
            }
          }

          await phase(ExecutionStage.validating);
          primaryCopy = await restore(primaryFile, preserved.primary);
          if (companionFile != null) {
            companionCopy = await restore(companionFile, additional!);
          }
        }
        late WindowsPath converted;
        ArtifactStamp? nativeInputStamp;
        expected = await stage.withVerifiedFile(primaryFile, (
          primaryStamp,
        ) async {
          final original = await media.inspect(
            engines.ffprobe,
            primaryFile,
            signal,
          );
          final primary = _track(
            original,
            primaryStamp,
            selection?.primary.id ?? preserved!.primary.formatId,
          );
          Future<MediaExpectation> convert(
            ProbedMedia? companion,
            ArtifactStamp? companionStamp,
          ) async {
            final secondary = companion == null
                ? null
                : _track(
                    companion,
                    companionStamp!,
                    selection?.audio?.id ?? preserved!.companion!.formatId,
                  );
            final audio = companionFile == null
                ? original.audio
                : companion?.audio;
            final onlyAudio = plan.profile.format == 'mp3';
            final height = primary.height;
            final compatible = onlyAudio
                ? audio != null &&
                      primary.videoCodec == null &&
                      secondary == null
                : height != null &&
                      height > 0 &&
                      height <= _cap(plan.profile) &&
                      (selection == null ||
                          (height == selection.primary.height &&
                              selection.hasAudio == (audio != null))) &&
                      (secondary == null ||
                          (secondary.audioCodec != null &&
                              _durationCompatible(
                                primary.durationMs,
                                secondary.durationMs,
                              )));
            if (!compatible ||
                (native != null &&
                    (!_trackMatches(native.primary, primary) ||
                        !_trackMatches(native.companion, secondary))) ||
                (sourceDuration != null &&
                    !_durationCompatible(primary.durationMs, sourceDuration))) {
              throw ExecutionFailure(
                preserved == null
                    ? ExecutionIssue.validation
                    : ExecutionIssue.preservedSource,
              );
            }
            if (preserved == null) {
              await _database(
                () => _jobs.recordSources(plan, attempt, (
                  staging: WindowsPath.parse(
                    stage.directory.path,
                    localOnly: true,
                  ),
                  primary: primary,
                  companion: secondary,
                  artist: metadata.artist,
                  album: metadata.album,
                  year: metadata.year,
                )),
              );
            } else if (!_sameTrack(primary, preserved.primary) ||
                (secondary != null &&
                    !_sameTrack(secondary, preserved.companion!))) {
              throw const ExecutionFailure(ExecutionIssue.preservedSource);
            }
            if (!keepOriginal) {
              owned[primaryFile] = primaryStamp;
              if (companionFile != null) owned[companionFile] = companionStamp!;
            }
            await beginProcessing();
            if (native != null) {
              if (companionFile == null) {
                converted = primaryFile;
                nativeInputStamp = primaryStamp;
              } else {
                await phase(ExecutionStage.merging);
                converted = path('midia.${native.extension}');
                await media.joinNative(
                  engines.ffmpeg!,
                  native,
                  primaryFile,
                  original,
                  companionFile,
                  companion!,
                  converted,
                  signal,
                  ticks,
                );
              }
              return _nativeExpectation(native, original.durationMs);
            }
            if (companionFile != null) await phase(ExecutionStage.merging);
            await phase(ExecutionStage.converting);
            final options = claimed.conversion;
            final remux = !onlyAudio && media.canCopyVideo(original, options);
            final candidates = onlyAudio || remux
                ? const [EncoderCandidate(VideoEncoder.cpu)]
                : conversionOrder(
                    options,
                    options.encoder == VideoEncoder.cpu
                        ? []
                        : await diagnostics.forConversion(
                            engines.ffmpeg!,
                            engines.ffprobe,
                            signal,
                            profile: options.profile,
                            width: original.video?.width ?? 1280,
                            height: height!,
                          ),
                  );
            if (candidates.isEmpty) {
              await _database(
                () => _jobs.recordEncoder(
                  id,
                  attempt,
                  options.encoder.codec ?? 'automatic',
                  options.device,
                  'unavailable',
                ),
              );
              throw const ExecutionFailure(ExecutionIssue.encoderUnavailable);
            }
            if (!onlyAudio &&
                !remux &&
                options.encoder.vendor != null &&
                !candidates.first.hardware) {
              await _database(
                () => _jobs.recordEncoder(
                  id,
                  attempt,
                  options.encoder.codec!,
                  options.device,
                  'unavailable',
                ),
              );
              warnings.add(
                '${options.encoder.label} não passou no teste. Conversão pela CPU.',
              );
            }
            for (final (number, candidate) in candidates.indexed) {
              converted = path(
                number == 0
                    ? 'midia.${plan.profile.format}'
                    : 'midia-$number.${plan.profile.format}',
              );
              final encoder = onlyAudio
                  ? 'libmp3lame'
                  : remux
                  ? 'copy'
                  : candidate.codec;
              converting = (
                encoder: encoder,
                gpu: candidate.label,
                profile: onlyAudio || remux ? null : options.profile,
                fps: null,
                speed: null,
                elapsedSeconds: 0,
                etaSeconds: null,
              );
              _cancelled(signal);
              await _database(
                () => _jobs.recordEncoder(
                  id,
                  attempt,
                  encoder,
                  candidate.device,
                  'started',
                ),
              );
              ticks(null, true);
              try {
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
                  preferences: options,
                  videoEncoder: candidate,
                );
              } on ExecutionFailure catch (error) {
                await _database(
                  () => _jobs.recordEncoder(
                    id,
                    attempt,
                    encoder,
                    candidate.device,
                    error.detail == null
                        ? error.issue.name
                        : '${error.issue.name}: ${error.detail}',
                  ),
                );
                if (error.issue != ExecutionIssue.hardwareEncoding ||
                    number + 1 >= candidates.length ||
                    signal.isCancelled) {
                  rethrow;
                }
                warnings.add(
                  '${candidate.encoder.label}: ${error.detail ?? error.issue.label} '
                  'A conversão foi reiniciada com ${candidates[number + 1].encoder.label}.',
                );
                continue;
              }
              await _database(
                () => _jobs.recordEncoder(
                  id,
                  attempt,
                  encoder,
                  candidate.device,
                  'encoded',
                ),
              );
              break;
            }
            return MediaExpectation(
              format: plan.profile.format,
              height: onlyAudio ? null : height,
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
          }

          if (companionFile == null) return convert(null, null);
          return stage.withVerifiedFile(
            companionFile,
            (stamp) async => convert(
              await media.inspect(engines.ffprobe, companionFile!, signal),
              stamp,
            ),
            expected: companionCopy,
          );
        }, expected: primaryCopy);
        if (nativeInputStamp != null && keepOriginal) {
          converted = path('copia.${native!.extension}');
          nativeInputStamp = await stage.copyVerified(
            primaryFile,
            nativeInputStamp!,
            converted,
            cancellation: signal,
          );
        }
        await phase(ExecutionStage.validating);
        final base = await _validate(
          stage,
          media,
          engines.ffprobe,
          converted,
          expected,
          signal,
          requiredStamp: nativeInputStamp,
        );
        if (!keepOriginal) owned[converted] = base.$2;
        final decorated = native != null
            ? (converted, base)
            : await _decorate(
                stage,
                converted,
                base,
                plan,
                metadata,
                media,
                engines,
                path,
                remember,
                expected,
                signal,
                warnings,
              );
        staged = decorated.$1;
        finalMedia = decorated.$2;
      }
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
      if (plan.subtitlesPending && captionService == null) {
        warnings.add(
          'As preferências de legenda foram preservadas para a P05.',
        );
      }
      var publicationFile = staged;
      var publicationProof = finalMedia.$2;
      ({int attempt, SubtitleTarget target, PublicationIntent intent})?
      embedded;
      if (caption case final prepared?
          when output!.subtitleMode != SubtitleMode.separate) {
        int? captionAttempt;
        try {
          final version = await captionService!.embedInto(
            stage,
            staged,
            finalMedia.$2,
            prepared,
            finalExpectation,
            signal,
          );
          final target = targetFor(
            plan,
            prepared.track,
            output.subtitleFormat,
            SubtitleMode.embedded,
            jobId: plan.id,
          );
          captionAttempt = await captionService.repository.reserve(target);
          final intent = (
            staging: version.file,
            path: plan.file,
            observation: version.stamp,
            media: finalExpectation,
            backup: plan.replacement == null
                ? null
                : stage.file('anterior.backup').value,
          );
          await captionService.repository.stage(
            captionAttempt,
            stage.directory.path,
            stage.physicalKey,
          );
          await captionService.repository.prepare(
            captionAttempt,
            intent,
            previous: plan.replacement,
          );
          embedded = (attempt: captionAttempt, target: target, intent: intent);
          publicationFile = version.file;
          publicationProof = version.stamp;
        } on ExecutionFailure catch (error) {
          if (error.issue == ExecutionIssue.cancelled) rethrow;
          warnings.add(
            'A faixa de legenda ficou pendente. ${error.issue.label}',
          );
          if (captionAttempt != null) {
            await captionService!.repository.fail(captionAttempt, error.issue);
          } else {
            await captionNote(error.issue);
          }
        } catch (_) {
          warnings.add('A faixa de legenda ficou pendente.');
          await captionNote(ExecutionIssue.io);
        }
      }
      _cancelled(signal);
      await workspace.publish(
        publicationFile,
        publicationProof,
        finalExpectation,
        prepare: (intent) async {
          _cancelled(signal);
          worker?.beginPublication();
          await _database(() => _jobs.prepare(plan, attempt, intent));
          hasIntent = true;
          active = ExecutionStage.publishing;
          ticks(null, true);
        },
        complete: (intent) => _jobs.complete(plan, attempt, intent, warnings),
      );
      completed = true;
      worker?.endPublication();
      if (embedded case final registered?) {
        try {
          await captionService!.repository.complete(
            registered.attempt,
            registered.target,
            registered.intent,
          );
        } catch (_) {
          keepStageForSubtitle = true;
          worker?.reportIssue(
            ExecutionIssue.uncertain,
            preserveLocalWork: true,
          );
          await captionNote(ExecutionIssue.uncertain);
        }
      }
      if (caption case final prepared?
          when output!.subtitleMode != SubtitleMode.embedded) {
        try {
          final sidecar = await captionService!.requestedFormat(
            stage,
            prepared,
            output.subtitleFormat,
            captionMetadata?.durationMs,
            signal,
          );
          if (!keepOriginal) owned[sidecar.file] = sidecar.stamp;
          await captionService.publishSidecar(
            sidecarPlan(
              plan.videoId,
              plan.title,
              plan.directory,
              plan.directoryKey,
              sidecar.track,
              output.subtitleFormat,
            ),
            sidecar,
            output.subtitleFormat,
            signal,
            jobId: plan.id,
            onCritical: worker?.beginPublication,
          );
        } on ExecutionFailure catch (error) {
          if (error.issue == ExecutionIssue.uncertain ||
              error.issue == ExecutionIssue.database) {
            worker?.reportIssue(error.issue, preserveLocalWork: true);
          }
          await captionNote(error.issue);
        } catch (_) {
          await captionNote(ExecutionIssue.io);
        } finally {
          worker?.endPublication();
        }
      }
      active = ExecutionStage.done;
      ticks(null, true);
      return (stage: ExecutionStage.done, issue: null);
    } on ExecutionFailure catch (error) {
      worker?.reportIssue(error.issue);
      if (error.issue == ExecutionIssue.rateLimit &&
          worker?.noteRateLimit() == true &&
          onProviderLimit != null) {
        await onProviderLimit(DateTime.now().add(const Duration(minutes: 1)));
      }
      if (error.issue == ExecutionIssue.providerLimit &&
          onProviderLimit != null) {
        final now = DateTime.now();
        final deadline =
            error.retryNotBefore ?? now.add(const Duration(minutes: 1));
        await onProviderLimit(deadline);
      }
      return _finish(id, attempt, error, hasIntent);
    } on FileSystemException catch (error) {
      final issue = switch (error.osError?.errorCode) {
        5 || 32 || 33 => ExecutionIssue.permission,
        39 || 112 => ExecutionIssue.diskFull,
        80 || 183 => ExecutionIssue.conflict,
        _ => ExecutionIssue.io,
      };
      worker?.reportIssue(issue);
      return _finish(id, attempt, ExecutionFailure(issue), hasIntent);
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
      var removed = false;
      String? cleanupWarning;
      try {
        if (completed &&
            !keepStageForSubtitle &&
            workspace != null &&
            stagingIdentity != null) {
          removed = workspace.removeEmpty(stagingIdentity);
        }
      } catch (_) {
        cleanupWarning = 'Não foi possível remover a pasta temporária vazia.';
      } finally {
        workspace?.close();
      }
      if (stagingLog != null && (removed || cleanupWarning != null)) {
        try {
          await stagingLog.finishStaging(
            attempt,
            removed: removed,
            warning: cleanupWarning,
          );
        } catch (_) {
          // A confirmação da mídia precede a manutenção de staging.
        }
      }
    }
  }

  Future<void> _downloadTrack(
    YtDlpTransfer transfer,
    ExecutionEngines engines,
    ExecutionPlan plan,
    int attempt,
    WindowsStage stage,
    SourceFormat format,
    WindowsPath output,
    RemoteRepresentation? source,
    ProcessCancellation signal,
    void Function(MediaCounters) progress,
    List<String> warnings,
    Future<void> Function()? beforeProviderRequest,
  ) async {
    final repository = _jobs;
    final storage = repository is PartialTransferRepository
        ? repository as PartialTransferRepository
        : null;
    final previous = storage == null
        ? null
        : await _database(() => storage.partialFor(plan, format.id));
    if (source == null || storage == null) {
      if (previous != null) {
        warnings.add(
          'A origem atual exige nova transferência. O parcial foi preservado.',
        );
      }
      await beforeProviderRequest?.call();
      await transfer.download(engines, plan, format, output, signal, progress);
      return;
    }
    final path = stage.file('${p.windows.basename(output.value)}.part');
    ArtifactStamp? copy;
    if (previous != null) {
      if (previous.fingerprint != source.fingerprint ||
          previous.stamp.bytes >= source.length ||
          p.windows.basename(previous.file.value) !=
              p.windows.basename(path.value)) {
        warnings.add(
          'A origem atual exige nova transferência. O parcial foi preservado.',
        );
      } else {
        copy = await stage.copyVerified(
          previous.file,
          previous.stamp,
          path,
          cancellation: signal,
          priorStage: WindowsPath.parse(
            p.windows.dirname(previous.file.value),
            localOnly: true,
          ),
          priorStageIdentity: previous.directoryIdentity,
        );
        warnings.add(
          'Transferência retomada a partir de um parcial verificado.',
        );
      }
    }
    final clock = Stopwatch()..start();
    ArtifactStamp? interruptionProof;
    try {
      await beforeProviderRequest?.call();
      await partialTransfer.transfer(
        stage,
        source,
        path,
        output,
        copy,
        signal,
        (done, total) {
          final elapsed = clock.elapsedMilliseconds;
          final speed = elapsed == 0
              ? null
              : (done - (copy?.bytes ?? 0)) * 1000 / elapsed;
          progress((
            bytes: done,
            total: total,
            speed: speed,
            eta: speed == null || speed <= 0
                ? null
                : ((total - done) / speed).ceil(),
            fraction: done / total,
            fps: null,
            realtime: null,
            elapsedSeconds: null,
          ));
        },
        (stamp) => interruptionProof = stamp,
      );
    } on ExecutionFailure catch (error) {
      if (error.issue == ExecutionIssue.changed &&
          copy == null &&
          !signal.isCancelled) {
        await beforeProviderRequest?.call();
        await transfer.download(
          engines,
          plan,
          format,
          output,
          signal,
          progress,
        );
        return;
      }
      if ({
        ExecutionIssue.cancelled,
        ExecutionIssue.interrupted,
        ExecutionIssue.diskFull,
      }.contains(error.issue)) {
        if (interruptionProof case final stamp?) {
          await _database(
            () => storage.recordPartial(plan, attempt, (
              attempt: attempt,
              format: format.id,
              fingerprint: source.fingerprint,
              file: path,
              stamp: stamp,
              directoryIdentity: stage.physicalKey,
            )),
          );
        }
      }
      rethrow;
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

Future<bool> _retryDelay(ProcessCancellation cancellation, int attempt) async {
  final completed = Completer<bool>();
  final timer = Timer(
    Duration(seconds: 1 << (attempt - 1)),
    () => completed.complete(true),
  );
  final disconnect = cancellation.listen(() {
    if (!completed.isCompleted) completed.complete(false);
  });
  try {
    return await completed.future && !cancellation.isCancelled;
  } finally {
    disconnect();
    timer.cancel();
  }
}

Future<(WindowsPath, (ProbedMedia, ArtifactStamp))> _decorate(
  WindowsStage stage,
  WindowsPath input,
  (ProbedMedia, ArtifactStamp) base,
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
    return (
      decorated,
      await _validate(
        stage,
        media,
        engines.ffprobe,
        decorated,
        expected,
        signal,
      ),
    );
  } on ExecutionFailure catch (error) {
    if (error.issue == ExecutionIssue.cancelled) rethrow;
    warnings.add(
      'Os metadados ou a capa não puderam ser gravados. A mídia validada foi preservada.',
    );
    return (input, base);
  }
}

Future<(ProbedMedia, ArtifactStamp)> _validate(
  WindowsStage stage,
  FfMedia tool,
  WindowsPath ffprobe,
  WindowsPath file,
  MediaExpectation expected,
  ProcessCancellation signal, {
  ArtifactStamp? requiredStamp,
}) => stage.withVerifiedFile(file, (stamp) async {
  final probed = await tool.inspect(ffprobe, file, signal);
  if (stamp.bytes <= 0 ||
      !await matchesEbmlContainer(file.value, expected.format) ||
      validateProbe(probed.json, expected, diskBytes: stamp.bytes) !=
          ArtifactValidity.valid) {
    throw const ExecutionFailure(ExecutionIssue.validation);
  }
  return (probed, stamp);
}, expected: requiredStamp);

SourceFormat _transferTrack(NativeTrack track) => (
  id: track.id,
  height: track.height,
  bytes: track.bytes,
  video: track.videoCodec != null,
  audio: track.audioCodec != null,
  videoCodec: track.videoCodec,
  audioCodec: track.audioCodec,
  audioRate: track.audioRate,
  videoRate: track.videoRate,
);

bool _trackMatches(NativeTrack? planned, SourceTrack? actual) =>
    planned == null || actual == null
    ? planned == null && actual == null
    : planned.id == actual.formatId &&
          planned.height == actual.height &&
          planned.videoCodec == actual.videoCodec &&
          planned.audioCodec == actual.audioCodec;

MediaExpectation _nativeExpectation(NativePlan plan, int durationMs) =>
    MediaExpectation(
      format: plan.extension,
      height: plan.primary.height,
      durationMs: durationMs,
      videoCodec: plan.primary.videoCodec,
      audioCodec: plan.audioCodec,
      audio: plan.audioCodec == null
          ? AudioExpectation.absent
          : AudioExpectation.required,
    );

SourceTrack _track(ProbedMedia media, ArtifactStamp stamp, String format) {
  if (stamp.bytes <= 0 ||
      media.video?.codec == 'unknown' ||
      media.audio?.codec == 'unknown') {
    throw const ExecutionFailure(ExecutionIssue.validation);
  }
  return (
    formatId: format,
    stamp: stamp,
    durationMs: media.durationMs,
    height: media.video?.height,
    videoCodec: media.video?.codec,
    audioCodec: media.audio?.codec,
  );
}

bool _sameTrack(SourceTrack copy, SourceTrack original) =>
    copy.durationMs == original.durationMs &&
    copy.height == original.height &&
    copy.videoCodec == original.videoCodec &&
    copy.audioCodec == original.audioCodec;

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
