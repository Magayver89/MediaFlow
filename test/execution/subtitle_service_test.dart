import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_subtitle_repository.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/catalog/subtitle_selection.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/execution/subtitle_service.dart';
import 'package:mediaflow/services/execution/subtitle_text.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

import '../support/execution_fakes.dart';

const video = VideoMetadata(
  id: 'aBcDeFg1234',
  title: 'Minha Música',
  durationMs: 4000,
  officialLanguages: ['pt-BR', 'en', '../fora'],
  automaticLanguages: ['pt-BR', 'es'],
);
const vtt = 'WEBVTT\n\n00:00.100 --> 00:02.000\nAnotação em português.\n';
const srt = '1\n00:00:00,100 --> 00:00:02,000\nAnotação em português.\n';

void main() {
  test('preferência, versões oficiais e idioma explícito sem substituição', () {
    expect(chooseSubtitle(video), (language: 'pt-BR', automatic: false));
    expect(chooseSubtitle(video, explicit: 'pt-br', allowAutomatic: true), (
      language: 'pt-BR',
      automatic: false,
    ));
    expect(chooseSubtitle(video, explicit: 'es'), isNull);
    expect(chooseSubtitle(video, explicit: 'es', allowAutomatic: true), (
      language: 'es',
      automatic: true,
    ));
    expect(
      chooseSubtitle(video, explicit: '../fora', allowAutomatic: true),
      isNull,
    );
    expect(chooseSubtitle(video, explicit: 'de', allowAutomatic: true), isNull);
    expect(OutputOptions().subtitles, isFalse);
  });

  test('valida SRT, VTT e Unicode e recusa legendas truncadas', () {
    expect(subtitleStructure(vtt, SubtitleFormat.vtt), isTrue);
    expect(subtitleStructure(srt, SubtitleFormat.srt), isTrue);
    expect(subtitleStructure(vtt, SubtitleFormat.vtt, durationMs: 500), isTrue);
    expect(
      subtitleStructure(
        vtt.replaceFirst('02.000', '42.000'),
        SubtitleFormat.vtt,
        durationMs: 4000,
      ),
      isFalse,
    );
    expect(
      subtitleStructure('WEBVTT\n\n00:00.100 --> ', SubtitleFormat.vtt),
      isFalse,
    );
    expect(
      subtitleStructure(
        srt.replaceFirst('02,000', '00,000'),
        SubtitleFormat.srt,
      ),
      isFalse,
    );
    expect(subtitleStructure('\u0000$srt', SubtitleFormat.srt), isFalse);
  });

  for (final format in SubtitleFormat.values) {
    test(
      'publica ${format.name.toUpperCase()} independente no NTFS e no SQLite',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'mediaflow-legenda-',
        );
        addTearDown(() => root.delete(recursive: true));
        final db = p.join(root.path, 'subtitles.db');
        final destination = WindowsPath.parse(root.path, localOnly: true);
        await SqliteCatalogRepository(
          db,
        ).saveMetadata(const CatalogResult([(position: 1, video: video)]));
        final store = SqliteSubtitleRepository(db);
        final runner = _CaptionRunner();
        final service = SubtitleService(
          store,
          const _Catalog(),
          FixtureEngineSettings(),
          EngineManager(runner, FixtureEngineFiles()),
          runner,
          p.join(root.path, 'execution.lock'),
        );
        Future<SubtitleResult> download() => service.downloadOnly(
          videoId: video.id!,
          title: video.title!,
          destination: destination,
          options: OutputOptions(
            subtitles: true,
            language: 'pt-BR',
            subtitleFormat: format,
          ),
          signal: ProcessCancellation(),
        );
        expect(await download(), SubtitleResult.separate);
        final path = p.join(root.path, 'Minha Música.pt-BR.${format.name}');
        expect(
          await File(path).readAsString(),
          format == SubtitleFormat.srt ? srt : vtt,
        );
        final entries = await store.entries();
        expect(entries.single.state, 'succeeded');
        expect(entries.single.mediaArtifactId, isNull);
        expect(entries.single.source, 'official');
        expect(
          (await store.verifiedFile(entries.single.id))!.stamp.sha256,
          hasLength(64),
        );
        expect(
          runner.requests
              .where(
                (request) => request.executable.value.endsWith('yt-dlp.exe'),
              )
              .single
              .arguments,
          containsAll([
            '--skip-download',
            '--write-subs',
            '--no-write-auto-subs',
          ]),
        );
        expect(
          runner.requests.any(
            (request) => request.arguments.contains('--format'),
          ),
          isFalse,
        );
        await expectLater(
          download(),
          throwsA(
            isA<ExecutionFailure>().having(
              (failure) => failure.issue,
              'issue',
              ExecutionIssue.conflict,
            ),
          ),
        );
        expect(
          await File(path).readAsString(),
          format == SubtitleFormat.srt ? srt : vtt,
        );
        await File(path).delete();
        expect(await download(), SubtitleResult.separate);
        expect(await store.verifiedFile(entries.single.id), isNull);
        final history = await store.entries();
        expect(history.first.state, 'succeeded');
        expect(history.last.id, entries.single.id);
        expect(history.last.state, 'missing');
      },
      skip: !Platform.isWindows,
    );
  }

  test(
    'legenda separada do mesmo idioma coexiste com faixa publicada em MP4',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'mediaflow-legenda-ambos-',
      );
      addTearDown(() => root.delete(recursive: true));
      final db = p.join(root.path, 'subtitles.db');
      final destination = WindowsPath.parse(root.path, localOnly: true);
      final existing = p.join(root.path, 'Minha Música.mp4');
      await File(existing).writeAsString('mídia sintética preservada');
      await SqliteCatalogRepository(
        db,
      ).saveMetadata(const CatalogResult([(position: 1, video: video)]));
      final store = MediaDatabase.open(File(db));
      try {
        store.connection.execute(
          '''
        INSERT INTO jobs(id,youtube_id,output_profile,output_format,quality,
          destination,destination_key,status,created_at,updated_at)
        VALUES (1,?,'mp4','mp4','original',?,?,'succeeded',1,1)
      ''',
          [video.id, destination.value, destination.identity],
        );
        store.connection.execute(
          'INSERT INTO artifacts(id,job_id,path,bytes,created_at) VALUES (1,1,?,1,1)',
          [existing],
        );
        store.connection.execute(
          '''
        INSERT INTO subtitle_attempts(id,youtube_id,media_artifact_id,language,source,format,
          mode,destination,path,path_key,state,created_at,updated_at)
        VALUES (1,?,1,'pt-BR','official','srt','embedded',?,?,?,'succeeded',1,1)
      ''',
          [video.id, destination.value, existing, existing.toLowerCase()],
        );
        store.connection.execute(
          '''
        INSERT INTO subtitle_artifacts(attempt_id,youtube_id,media_artifact_id,language,
          source,format,mode,destination_key,path,path_key,stamp,bytes,created_at)
        VALUES (1,?,1,'pt-BR','official','mov_text','embedded',?,?,?,'{}',1,1)
      ''',
          [video.id, destination.identity, existing, existing.toLowerCase()],
        );
      } finally {
        store.close();
      }
      final subtitles = SqliteSubtitleRepository(db);
      final runner = _CaptionRunner();
      final service = SubtitleService(
        subtitles,
        const _Catalog(),
        FixtureEngineSettings(),
        EngineManager(runner, FixtureEngineFiles()),
        runner,
        p.join(root.path, 'execution.lock'),
      );
      expect(
        await service.downloadOnly(
          videoId: video.id!,
          title: video.title!,
          destination: destination,
          options: OutputOptions(subtitles: true, language: 'pt-BR'),
          signal: ProcessCancellation(),
          mediaArtifactId: 1,
        ),
        SubtitleResult.separate,
      );
      final entries = await subtitles.entries(artifactId: 1);
      expect(entries.map((entry) => entry.mode), ['separate', 'embedded']);
      expect(entries.map((entry) => entry.state), everyElement('succeeded'));
      expect(await File(existing).readAsString(), 'mídia sintética preservada');
    },
    skip: !Platform.isWindows,
  );

  test('HTTP 429 distingue limite global e interpreta Retry-After', () {
    final now = DateTime.utc(2026, 12, 13, 18);
    expect(
      classifyDiagnostic('ERROR: HTTP Error 429', QueryKind.video, 1),
      QueryProblem.rateLimit,
    );
    const diagnostic = 'ERROR: HTTP Error 429\nRetry-After: 90';
    expect(
      classifyDiagnostic(diagnostic, QueryKind.video, 1),
      QueryProblem.providerLimit,
    );
    expect(
      retryAfter(diagnostic, now: now),
      now.add(const Duration(seconds: 90)),
    );
    expect(retryAfter('Retry-After: invalid', now: now), isNull);
    expect(
      classifyDiagnostic(
        'ERROR: HTTP Error 503\nRetry-After: 90',
        QueryKind.video,
        1,
      ),
      QueryProblem.providerLimit,
    );
    expect(
      classifyDiagnostic('ERROR: HTTP Error 408', QueryKind.video, 1),
      QueryProblem.transient,
    );
  });
}

final class _Catalog implements MetadataService {
  const _Catalog();
  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation signal,
  ) async => const CatalogResult([(position: 1, video: video)]);
}

final class _CaptionRunner implements ProcessRunner {
  final requests = <ProcessRequest>[];
  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    requests.add(request);
    final args = request.arguments;
    if (request.executable.value.endsWith('yt-dlp.exe')) {
      expect(args, contains('--skip-download'));
      expect(args, contains('^pt-BR\$'));
      await File(
        p.join(request.workingDirectory.value, 'legenda.pt-BR.vtt'),
      ).writeAsString(vtt);
    } else {
      expect(args, contains('srt'));
      await File(args.last).writeAsString(srt);
    }
    return const ProcessReport(ProcessOutcome.exited, exitCode: 0);
  }
}
