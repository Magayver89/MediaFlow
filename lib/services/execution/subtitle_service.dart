import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/windows_path.dart';
import '../../domain/catalog/artifact_validation.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/subtitle_repository.dart';
import '../../domain/catalog/subtitle_selection.dart';
import '../../domain/catalog/youtube_link.dart';
import '../../domain/execution/execution.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../../domain/persistence/job_repository.dart';
import '../../domain/persistence/download_library.dart';
import '../catalog/artifact_observation.dart';
import '../catalog/local_media_validation.dart';
import '../catalog/windows_planning_paths.dart';
import '../catalog/youtube_metadata_service.dart';
import '../engines/engine_manager.dart';
import '../infrastructure/youtube_access.dart';
import '../process/process_runner.dart';
import 'external_media.dart';
import 'media_publication_recovery.dart';
import 'subtitle_text.dart';
import 'windows_publication.dart';

typedef PreparedSubtitle = ({
  SubtitleTrack track,
  WindowsPath file,
  ArtifactStamp stamp,
});

enum SubtitleResult {
  separate,
  embedded,
  both,
  embeddedWithSidecarIssue,
  unavailable,
}

final class SubtitleService {
  const SubtitleService(
    this.repository,
    this.metadata,
    this._settings,
    this._engines,
    this._runner,
    this._lockPath, {
    this.publication = const WindowsPublication(),
    this.onProviderLimit,
    this.mediaRecovery,
    this.access,
  });

  final SubtitleRepository repository;
  final MetadataService metadata;
  final InfrastructureSettingsRepository _settings;
  final EngineManager _engines;
  final ProcessRunner _runner;
  final String _lockPath;
  final WindowsPublication publication;
  final Future<void> Function(DateTime)? onProviderLimit;
  final MediaPublicationRecovery? mediaRecovery;
  final YoutubeAccess? access;

  Future<VideoMetadata> available(String videoId, ProcessCancellation signal) =>
      _exclusive(
        () async => availableWhileHeld(
          videoId,
          signal,
          session: await access?.session(),
        ),
      );

  Future<VideoMetadata> availableWhileHeld(
    String videoId,
    ProcessCancellation signal, {
    AccessSession? session,
  }) async {
    if (!YoutubeLink.validVideoId(videoId)) {
      throw const ExecutionFailure(ExecutionIssue.validation);
    }
    try {
      final link = YoutubeLink.parse(
        'https://www.youtube.com/watch?v=$videoId',
      );
      final catalog = metadata;
      final response = catalog is YoutubeMetadataService
          ? await catalog.queryWithAccess(
              link,
              QueryKind.video,
              signal,
              session: session,
            )
          : await catalog.query(link, QueryKind.video, signal);
      final video = response.items.single.video;
      if (video.id != videoId) {
        throw const ExecutionFailure(ExecutionIssue.changed);
      }
      return video;
    } on QueryFailure catch (error) {
      throw ExecutionFailure(
        switch (error.problem) {
          QueryProblem.robot => ExecutionIssue.robot,
          QueryProblem.captcha => ExecutionIssue.captcha,
          QueryProblem.authentication => ExecutionIssue.authentication,
          QueryProblem.accessSourceChanged =>
            ExecutionIssue.accessSourceChanged,
          QueryProblem.sessionExpired => ExecutionIssue.sessionExpired,
          QueryProblem.accessDenied => ExecutionIssue.accessDenied,
          QueryProblem.providerLimit => ExecutionIssue.providerLimit,
          QueryProblem.rateLimit => ExecutionIssue.rateLimit,
          QueryProblem.network => ExecutionIssue.network,
          QueryProblem.missingEngine => ExecutionIssue.missingEngine,
          QueryProblem.cancelled => ExecutionIssue.cancelled,
          QueryProblem.videoUnavailable => ExecutionIssue.unavailable,
          _ => ExecutionIssue.validation,
        },
        null,
        error.retryNotBefore,
      );
    }
  }

  Future<PreparedSubtitle?> downloadInto(
    WindowsStage stage,
    VideoMetadata video,
    OutputOptions options,
    ProcessCancellation signal, {
    AccessSession? session,
  }) async {
    final track = chooseSubtitle(
      video,
      explicit: options.language,
      allowAutomatic: options.allowAutomatic,
    );
    if (track == null) return null;
    final ytDlp = await _engine(EngineKind.ytDlp);
    final deno = (await _engines.resolveEngine(
      EngineKind.deno,
      await _settings.load(),
    )).executable;
    final vtt = stage.file('legenda.${track.language}.vtt');
    final directory = WindowsPath.parse(stage.directory.path, localOnly: true);
    await YtDlpTransfer(
      _runner,
      session: session,
    ).subtitle(ytDlp, deno, video.id!, track, directory, signal);
    if (!await File(vtt.value).exists()) {
      throw const ExecutionFailure(
        ExecutionIssue.validation,
        'A legenda anunciada não foi recebida.',
      );
    }
    final stamp = await stage.withVerifiedFile(vtt, (stamp) async {
      if (!await validateSubtitle(
        File(vtt.value),
        SubtitleFormat.vtt,
        durationMs: video.durationMs,
      )) {
        throw const ExecutionFailure(
          ExecutionIssue.validation,
          'Legenda incompleta ou inválida.',
        );
      }
      return stamp;
    });
    return (track: track, file: vtt, stamp: stamp);
  }

  Future<PreparedSubtitle> requestedFormat(
    WindowsStage stage,
    PreparedSubtitle raw,
    SubtitleFormat format,
    int? durationMs,
    ProcessCancellation signal,
  ) async {
    if (format == SubtitleFormat.vtt) return raw;
    final ffmpeg = await _engine(EngineKind.ffmpeg);
    final output = stage.file('legenda-convertida.srt');
    await stage.withVerifiedFile(raw.file, (_) async {
      await FfMedia(
        _runner,
      ).formatSubtitle(ffmpeg, raw.file, format, output, signal);
    }, expected: raw.stamp);
    final checked = await stage.withVerifiedFile(output, (proof) async {
      if (!await validateSubtitle(
        File(output.value),
        format,
        durationMs: durationMs,
      )) {
        throw const ExecutionFailure(
          ExecutionIssue.validation,
          'Legenda convertida inválida.',
        );
      }
      return proof;
    });
    return (track: raw.track, file: output, stamp: checked);
  }

  Future<({WindowsPath file, ArtifactStamp stamp})> embedInto(
    WindowsStage stage,
    WindowsPath media,
    ArtifactStamp proof,
    PreparedSubtitle caption,
    MediaExpectation expected,
    ProcessCancellation signal,
  ) async {
    if (expected.format != 'mp4') {
      throw const ExecutionFailure(ExecutionIssue.validation);
    }
    final ffmpeg = await _engine(EngineKind.ffmpeg);
    final ffprobe = await _engine(EngineKind.ffprobe);
    final ff = FfMedia(_runner);
    final output = stage.file('midia-com-legenda.mp4');
    final tracks = await stage.withVerifiedFile(media, (_) async {
      final input = await ff.inspect(ffprobe, media, signal);
      final streamInfo = _streams(input.json);
      if (streamInfo.any(
        (stream) => _trackMatches(stream, caption.track.language),
      )) {
        throw const ExecutionFailure(
          ExecutionIssue.conflict,
          'A mídia já contém uma faixa nesse idioma.',
        );
      }
      final before = streamInfo
          .where((stream) => stream['codec_type'] == 'subtitle')
          .length;
      await stage.withVerifiedFile(
        caption.file,
        (_) => ff.appendSubtitle(
          ffmpeg,
          media,
          caption.file,
          output,
          caption.track.language,
          before,
          input.durationMs,
          signal,
        ),
        expected: caption.stamp,
      );
      return streamInfo;
    }, expected: proof);
    final outputExpectations = MediaExpectation(
      format: expected.format,
      height: expected.height,
      bitrateKbps: expected.bitrateKbps,
      durationMs: expected.durationMs,
      videoCodec: expected.videoCodec,
      audioCodec: expected.audioCodec,
      audio: expected.audio,
    );
    final stamp = await stage.withVerifiedFile(output, (stamp) async {
      final probed = await ff.inspect(ffprobe, output, signal);
      final outputStreams = _streams(probed.json);
      final before = tracks
          .where((stream) => stream['codec_type'] == 'subtitle')
          .length;
      final after = outputStreams
          .where((stream) => stream['codec_type'] == 'subtitle')
          .length;
      if (validateProbe(
                probed.json,
                outputExpectations,
                diskBytes: stamp.bytes,
              ) !=
              ArtifactValidity.valid ||
          _essentials(tracks) != _essentials(outputStreams) ||
          after != before + 1 ||
          !outputStreams.any(
            (stream) => _trackMatches(stream, caption.track.language),
          )) {
        throw const ExecutionFailure(
          ExecutionIssue.validation,
          'A faixa selecionável não foi confirmada.',
        );
      }
      return stamp;
    });
    return (file: output, stamp: stamp);
  }

  Future<SubtitleResult> downloadOnly({
    required String videoId,
    required String title,
    required WindowsPath destination,
    required OutputOptions options,
    required ProcessCancellation signal,
    int? mediaArtifactId,
  }) => _exclusive(() async {
    final session = await access?.session();
    final video = await availableWhileHeld(videoId, signal, session: session);
    final selected = chooseSubtitle(
      video,
      explicit: options.language,
      allowAutomatic: options.allowAutomatic,
    );
    if (selected == null) {
      await repository.note(
        videoId: videoId,
        jobId: null,
        artifactId: mediaArtifactId,
        destination: destination,
        options: options,
      );
      return SubtitleResult.unavailable;
    }
    final plan = sidecarPlan(
      videoId,
      title,
      destination,
      destination.identity,
      selected,
      options.subtitleFormat,
    );
    final stage = await publication.createStage(plan);
    try {
      final raw = (await downloadInto(
        stage,
        video,
        options,
        signal,
        session: session,
      ))!;
      final payload = await requestedFormat(
        stage,
        raw,
        options.subtitleFormat,
        video.durationMs,
        signal,
      );
      await publishSidecar(
        plan,
        payload,
        options.subtitleFormat,
        signal,
        artifactId: mediaArtifactId,
      );
      try {
        await stage.removeOwned(payload.file, payload.stamp);
        if (payload.file != raw.file) {
          await stage.removeOwned(raw.file, raw.stamp);
        }
        stage.removeEmpty(stage.physicalKey);
      } on ExecutionFailure {
        // A confirmação do arquivo tem precedência sobre a limpeza.
      }
      return SubtitleResult.separate;
    } on ExecutionFailure catch (error) {
      await repository.note(
        videoId: videoId,
        jobId: null,
        artifactId: mediaArtifactId,
        destination: destination,
        options: options,
        issue: error.issue,
      );
      rethrow;
    } finally {
      stage.close();
    }
  });

  Future<void> publishSidecar(
    ExecutionPlan targetPlan,
    PreparedSubtitle input,
    SubtitleFormat format,
    ProcessCancellation signal, {
    int? jobId,
    int? artifactId,
    void Function()? onCritical,
  }) async {
    final target = targetFor(
      targetPlan,
      input.track,
      format,
      SubtitleMode.separate,
      jobId: jobId,
      artifactId: artifactId,
    );
    final attempt = await repository.reserve(target);
    WindowsStage? stage;
    try {
      stage = await publication.createStage(targetPlan);
      await repository.stage(attempt, stage.directory.path, stage.physicalKey);
      final staged = stage.file('publicacao.${format.name}');
      final checked = await stage.copyVerified(
        input.file,
        input.stamp,
        staged,
        cancellation: signal,
        priorStage: WindowsPath.parse(
          p.windows.dirname(input.file.value),
          localOnly: true,
        ),
      );
      await stage.withVerifiedFile(staged, (_) async {
        if (!await validateSubtitle(File(staged.value), format)) {
          throw const ExecutionFailure(ExecutionIssue.validation);
        }
      }, expected: checked);
      await stage.publish(
        staged,
        checked,
        MediaExpectation(format: format.name),
        prepare: (intent) async {
          if (signal.isCancelled) {
            throw const ExecutionFailure(ExecutionIssue.cancelled);
          }
          onCritical?.call();
          await repository.prepare(attempt, intent);
        },
        complete: (intent) => repository.complete(attempt, target, intent),
      );
      try {
        stage.removeEmpty(stage.physicalKey);
      } on ExecutionFailure {
        // A legenda publicada e sua atestação continuam válidas.
      }
    } on ExecutionFailure catch (error) {
      await repository.fail(attempt, error.issue);
      rethrow;
    } catch (_) {
      await repository.fail(attempt, ExecutionIssue.io);
      rethrow;
    } finally {
      stage?.close();
    }
  }

  Future<SubtitleResult> embedExisting(
    LibraryEntry entry,
    OutputOptions options,
    ProcessCancellation signal,
  ) => _exclusive(() async {
    final storage = repository;
    if (storage is! ExistingMediaSubtitles ||
        entry.mode != 'mp4' ||
        await inspectLibraryFile(entry.file) != LibraryFileState.available) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    final existing = storage as ExistingMediaSubtitles;
    final file = WindowsPath.parse(entry.file.path, localOnly: true);
    final stamp = await observeArtifact(file);
    if (stamp == null ||
        stamp.sha256 != entry.file.sha256 ||
        stamp.physicalKey != entry.file.physicalKey ||
        stamp.bytes != entry.file.bytes) {
      throw const ExecutionFailure(ExecutionIssue.changed);
    }
    final directory = WindowsPath.parse(
      p.windows.dirname(file.value),
      localOnly: true,
    );
    final session = await access?.session();
    final video = await availableWhileHeld(
      entry.videoId,
      signal,
      session: session,
    );
    final selected = chooseSubtitle(
      video,
      explicit: options.language,
      allowAutomatic: options.allowAutomatic,
    );
    if (selected == null) {
      await repository.note(
        videoId: entry.videoId,
        jobId: null,
        artifactId: entry.id,
        destination: directory,
        options: options,
      );
      return SubtitleResult.unavailable;
    }
    final plan = ExecutionPlan(
      id: entry.jobId,
      videoId: entry.videoId,
      title: entry.title,
      profile: const OutputProfile.video(VideoQuality.original),
      directory: directory,
      directoryKey: directory.identity,
      file: file,
      fileKey: file.identity,
      playlistId: null,
      subtitlesPending: false,
      replacement: stamp,
    );
    final target = targetFor(
      plan,
      selected,
      options.subtitleFormat,
      SubtitleMode.embedded,
      artifactId: entry.id,
    );
    await existing.assertReplacement(target, stamp);
    final attempt = await repository.reserve(target);
    WindowsStage? stage;
    try {
      stage = await publication.createStage(plan);
      final working = stage;
      await repository.stage(
        attempt,
        working.directory.path,
        working.physicalKey,
      );
      final raw = (await downloadInto(
        working,
        video,
        options,
        signal,
        session: session,
      ))!;
      final copy = working.file('midia-anterior.mp4');
      final checked = await working.copyVerified(
        file,
        stamp,
        copy,
        cancellation: signal,
      );
      final expected = MediaExpectation(
        format: 'mp4',
        height: entry.height,
        durationMs: entry.durationMs,
        videoCodec: entry.videoCodec,
        audioCodec: entry.audioCodec,
      );
      final updated = await embedInto(
        working,
        copy,
        checked,
        raw,
        expected,
        signal,
      );
      await working.publish(
        updated.file,
        updated.stamp,
        expected,
        prepare: (intent) async {
          if (signal.isCancelled) {
            throw const ExecutionFailure(ExecutionIssue.cancelled);
          }
          await existing.assertReplacement(target, stamp);
          await repository.prepare(attempt, intent, previous: stamp);
        },
        complete: (intent) =>
            existing.completeReplacement(attempt, target, intent, stamp),
      );
      var sidecarPublished = false;
      if (options.subtitleMode == SubtitleMode.both) {
        try {
          final converted = await requestedFormat(
            working,
            raw,
            options.subtitleFormat,
            entry.durationMs,
            signal,
          );
          await publishSidecar(
            sidecarPlan(
              entry.videoId,
              entry.title,
              directory,
              directory.identity,
              raw.track,
              options.subtitleFormat,
            ),
            converted,
            options.subtitleFormat,
            signal,
            artifactId: entry.id,
          );
          sidecarPublished = true;
          if (converted.file != raw.file) {
            await working.removeOwned(converted.file, converted.stamp);
          }
        } catch (error) {
          if (!sidecarPublished) {
            try {
              await repository.note(
                videoId: entry.videoId,
                jobId: null,
                artifactId: entry.id,
                destination: directory,
                options: options,
                issue: error is ExecutionFailure
                    ? error.issue
                    : ExecutionIssue.io,
              );
            } catch (_) {
              // A publicação do MP4 já foi confirmada.
            }
          }
        }
      }
      try {
        await working.removeOwned(copy, checked);
        await working.removeOwned(raw.file, raw.stamp);
      } on ExecutionFailure {
        // A mídia já está confirmada. O staging fica para revisão.
      } on FileSystemException {
        // Falhas de limpeza não alteram o resultado publicado.
      }
      return options.subtitleMode != SubtitleMode.both
          ? SubtitleResult.embedded
          : sidecarPublished
          ? SubtitleResult.both
          : SubtitleResult.embeddedWithSidecarIssue;
    } on ExecutionFailure catch (error) {
      await repository.fail(attempt, error.issue);
      rethrow;
    } catch (_) {
      await repository.fail(attempt, ExecutionIssue.io);
      rethrow;
    } finally {
      stage?.close();
    }
  });

  Future<void> recoverWhileHeld() async {
    final storage = repository;
    if (storage is! SubtitleRecoveryRepository) return;
    final recovery = storage as SubtitleRecoveryRepository;
    await recovery.markInterrupted();
    for (final pending in await recovery.pendingPublications()) {
      final target = pending.target;
      final planned = ExecutionPlan(
        id: target.jobId ?? 0,
        videoId: target.videoId,
        title: target.title,
        profile: const OutputProfile.video(VideoQuality.original),
        directory: target.directory,
        directoryKey: target.directoryKey,
        file: target.file,
        fileKey: target.file.identity,
        playlistId: null,
        subtitlesPending: false,
        replacement: pending.previous,
      );
      await publication.reconcile(
        (
          plan: planned,
          attempt: pending.id,
          batch: null,
          intent: pending.intent,
          stagePath: pending.staging,
          stageIdentity: pending.stagingIdentity,
        ),
        validate: (path, expected) async {
          if (target.mode == SubtitleMode.separate) {
            return validateSubtitle(File(path.value), target.format);
          }
          final probe = await FfMedia(_runner).inspect(
            await _engine(EngineKind.ffprobe),
            path,
            ProcessCancellation(),
          );
          return validateProbe(
                    probe.json,
                    expected,
                    diskBytes: pending.intent.observation.bytes,
                  ) ==
                  ArtifactValidity.valid &&
              _streams(
                probe.json,
              ).any((stream) => _trackMatches(stream, target.track.language));
        },
        confirm: () async {
          if (target.artifactId != null &&
              pending.previous != null &&
              storage is ExistingMediaSubtitles) {
            final existing = storage as ExistingMediaSubtitles;
            await existing.completeReplacement(
              pending.id,
              target,
              pending.intent,
              pending.previous!,
            );
          } else {
            await repository.complete(pending.id, target, pending.intent);
          }
        },
        reopen: () => recovery.discardIntent(pending.id),
      );
    }
  }

  Future<T> _exclusive<T>(Future<T> Function() action) async {
    RandomAccessFile? file;
    try {
      try {
        file = await File(_lockPath).open(mode: FileMode.append);
        await file.lock(FileLock.exclusive, 0, 1);
      } on FileSystemException {
        throw const ExecutionFailure(ExecutionIssue.busy);
      }
      try {
        if (mediaRecovery case final recovery?) {
          try {
            await recovery.recoverWhileHeld();
            await recoverWhileHeld();
            await recovery.queue.assertPublicationsSettled();
          } on ExecutionFailure {
            rethrow;
          } catch (_) {
            throw const ExecutionFailure(ExecutionIssue.database);
          }
        }
        return await action();
      } on AccessFailure catch (error) {
        throw ExecutionFailure(
          ExecutionIssue.authentication,
          error.problem.label,
        );
      } on ExecutionFailure catch (error) {
        if (error.issue == ExecutionIssue.providerLimit) {
          await onProviderLimit?.call(
            error.retryNotBefore ??
                DateTime.now().add(const Duration(minutes: 1)),
          );
        }
        rethrow;
      }
    } finally {
      await file?.close();
    }
  }

  Future<WindowsPath> _engine(EngineKind kind) async {
    final candidate = await _engines.resolveEngine(
      kind,
      await _settings.load(),
    );
    return candidate.executable ??
        (throw ExecutionFailure(ExecutionIssue.missingEngine, kind.label));
  }
}

SubtitleTarget targetFor(
  ExecutionPlan plan,
  SubtitleTrack track,
  SubtitleFormat format,
  SubtitleMode mode, {
  int? jobId,
  int? artifactId,
}) => (
  videoId: plan.videoId,
  title: plan.title,
  directory: plan.directory,
  directoryKey: plan.directoryKey,
  file: plan.file,
  track: track,
  format: format,
  mode: mode,
  jobId: jobId,
  artifactId: artifactId,
);

ExecutionPlan sidecarPlan(
  String videoId,
  String title,
  WindowsPath directory,
  String directoryKey,
  SubtitleTrack track,
  SubtitleFormat format,
) {
  if (!validSubtitleLanguage(track.language)) {
    throw const ExecutionFailure(ExecutionIssue.validation);
  }
  final name = '${safeWindowsName(title)}.${track.language}.${format.name}';
  final file = WindowsPath.parse(
    p.windows.join(directory.value, name),
    localOnly: true,
  );
  return ExecutionPlan(
    id: 0,
    videoId: videoId,
    title: title,
    profile: const OutputProfile.video(VideoQuality.original),
    directory: directory,
    directoryKey: directoryKey,
    file: file,
    fileKey: file.identity,
    playlistId: null,
    subtitlesPending: false,
  );
}

List<Map> _streams(String probe) =>
    ((jsonDecode(probe) as Map)['streams'] as List).whereType<Map>().toList();

String _essentials(List<Map> streams) => jsonEncode([
  for (final stream in streams)
    if (stream['codec_type'] == 'audio' || stream['codec_type'] == 'video')
      [
        stream['codec_type'],
        stream['codec_name'],
        stream['width'],
        stream['height'],
      ],
]);

bool _trackMatches(Map stream, String language) {
  final tags = stream['tags'];
  return stream['codec_type'] == 'subtitle' &&
      stream['codec_name'] == 'mov_text' &&
      tags is Map &&
      tags['handler_name'] == language;
}
