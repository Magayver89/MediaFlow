import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/database_startup.dart';
import 'package:mediaflow/core/mediaflow_app.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/features/catalog/catalog_panel.dart';
import 'package:mediaflow/features/catalog/catalog_providers.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/features/downloads/execution_controller.dart';
import 'package:mediaflow/features/downloads/downloads_page.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

void registerP04NativeTests() {
  for (final retry in [false, true]) {
    testWidgets(
      retry
          ? 'Início exige confirmação do reprocessamento e exibe conversão'
          : 'Início exige confirmação e exibe progresso e resultado',
      (tester) async {
        final root = await Directory.systemTemp.createTemp('mediaflow-p04-ui-');
        addTearDown(() => root.delete(recursive: true));
        final service = _ExecutionFixture(retry);
        final settings = SqliteInfrastructureSettings(
          p.join(root.path, 'isolated.db'),
        );
        final boundary = GlobalKey();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        Future<void> mount() async {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                infrastructureSettingsProvider.overrideWithValue(settings),
                appearanceRepositoryProvider.overrideWithValue(
                  FileAppearanceRepository(root),
                ),
                executionServiceProvider.overrideWithValue(service),
                libraryEntriesProvider.overrideWith(
                  (ref) async => const [
                    (
                      id: 7,
                      jobId: 7,
                      videoId: 'aBcDeFg1234',
                      title: 'Clipe sintético publicado',
                      channel: 'Canal de teste',
                      playlist: 'Playlist de teste',
                      requested: 'low',
                      durationMs: 4000,
                      height: 480,
                      bitrate: null,
                      createdAt: 1796860800000,
                      file: (
                        path: r'D:\Validação\Clipe.mp4',
                        format: 'mp4',
                        bytes: 123456,
                        physicalKey: null,
                        sha256: null,
                        superseded: true,
                      ),
                    ),
                  ],
                ),
                metadataServiceProvider.overrideWithValue(_DuringRunMetadata()),
                executionTasksProvider.overrideWith(
                  (ref) async => [service.task],
                ),
              ],
              child: RepaintBoundary(
                key: boundary,
                child: const MediaFlowApp(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(CatalogPanel), findsOneWidget);
        }

        Future<void> capture(String name) async {
          final directory =
              Platform.environment['MEDIAFLOW_P04R2_SCREENSHOTS'] ??
              Platform.environment['MEDIAFLOW_P04R1_SCREENSHOTS'] ??
              Platform.environment['MEDIAFLOW_P04_SCREENSHOTS'];
          if (directory == null) return;
          await tester.runAsync(() async {
            final render =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final frame = await render.toImage();
            try {
              final data = (await frame.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              await File(p.join(directory, name)).writeAsBytes(
                data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
                flush: true,
              );
            } finally {
              frame.dispose();
            }
          });
        }

        await mount();
        expect(service.runs, isEmpty);
        final button = find.text(
          retry ? 'Tentar converter novamente' : 'Iniciar tarefa',
        );
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(service.runs, isEmpty);
        expect(
          find.text(retry ? 'Converter novamente?' : 'Prévia dos arquivos'),
          findsOneWidget,
        );
        await capture(
          retry ? 'reprocessamento-confirmacao.png' : 'inicio-confirmacao.png',
        );
        await tester.tap(find.text(retry ? 'Voltar' : 'Voltar e ajustar'));
        await tester.pumpAndSettle();
        expect(service.runs, isEmpty);

        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(retry ? 'Converter' : 'Confirmar e iniciar'),
        );
        await tester.pumpAndSettle();
        expect(service.runs.single, [1]);
        expect(service.attempts.single, retry ? 7 : null);
        expect(
          find.textContaining(retry ? 'Convertendo' : 'Baixando vídeo'),
          findsWidgets,
        );
        expect(
          find.textContaining('Legendas pendentes para a P05'),
          findsOneWidget,
        );
        expect(find.textContaining('50% da etapa'), findsOneWidget);
        expect(find.textContaining('100%'), findsNothing);
        if (retry) {
          expect(
            find.textContaining('Codificação por GPU · h264_qsv'),
            findsOneWidget,
          );
          expect(find.textContaining('41.5 FPS'), findsOneWidget);
          expect(find.textContaining('Falha ao converter'), findsNothing);
          expect(find.textContaining('MiB'), findsNothing);
        }
        await capture(
          retry ? 'reprocessamento-progresso.png' : 'download-progresso.png',
        );

        if (!retry) {
          await tester.tap(find.text('Limpar lista'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Limpar lista'));
          await tester.pumpAndSettle();
          expect(service.signal?.isCancelled, isFalse);
          await tester.tap(find.text('Downloads').first);
          await tester.pumpAndSettle();
          expect(find.text('Biblioteca de downloads'), findsOneWidget);
          expect(find.text('Clipe sintético publicado'), findsOneWidget);
          expect(find.text('Substituído'), findsOneWidget);
          expect(
            tester
                .widget<TextButton>(
                  find.widgetWithText(TextButton, 'Abrir arquivo'),
                )
                .onPressed,
            isNull,
          );
          await capture('biblioteca-local.png');
          await tester.tap(find.text('MP3'));
          await tester.pumpAndSettle();
          expect(
            find.text('Nenhum arquivo corresponde aos filtros.'),
            findsOneWidget,
          );
          await tester.tap(find.text('Início').first);
          await tester.pumpAndSettle();
          expect(service.signal?.isCancelled, isFalse);
          await tester.enterText(
            find.widgetWithText(TextField, 'Link do YouTube'),
            'https://youtu.be/aBcDeFg4321',
          );
          await tester.tap(find.text('Consultar'));
          await tester.pumpAndSettle();
          expect(find.text('Consulta durante a execução'), findsOneWidget);
          expect(service.runs, hasLength(1));
          final cancel = find.text('Cancelar lote');
          await tester.tap(cancel);
          await tester.pump();
          expect(service.signal?.isCancelled, isTrue);
        }
        service.finish();
        await tester.pumpAndSettle();
        expect(find.textContaining('1 concluídos'), findsWidgets);
        expect(find.textContaining('480p efetivos'), findsOneWidget);
        expect(find.text('Arquivo publicado'), findsOneWidget);
        expect(button, findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await mount();
        expect(service.runs, hasLength(1));
        expect(find.text('Arquivo publicado'), findsOneWidget);
      },
    );
  }
}

final class _ExecutionFixture implements ExecutionService {
  _ExecutionFixture(this.retry);
  final bool retry;
  final runs = <List<int>>[];
  final attempts = <int?>[];
  final _done = Completer<void>();
  ProcessCancellation? signal;

  ExecutionTask get task => (
    id: 1,
    title: 'Clipe de teste',
    profile: 'MP4 · Baixa',
    plannedPath: r'D:\Validação\Clipe de teste.mp4',
    publishedPath: _done.isCompleted
        ? r'D:\Validação\Clipe de teste.mp4'
        : null,
    stagingPath: null,
    height: _done.isCompleted ? 480 : null,
    bitrate: null,
    stage: _done.isCompleted
        ? ExecutionStage.done
        : retry
        ? ExecutionStage.failed
        : ExecutionStage.waiting,
    issue: retry && !_done.isCompleted ? ExecutionIssue.conversion : null,
    detail: null,
    warnings: const <String>[],
    runnable: !retry && !_done.isCompleted,
    subtitlesPending: true,
    encoder: retry && _done.isCompleted ? 'h264_qsv' : null,
    device: null,
    requiresReconciliation: false,
    retryAttempt: retry && !_done.isCompleted ? 7 : null,
  );

  void finish() => _done.complete();

  @override
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
  }) async {
    signal = cancellation;
    runs.add(jobs);
    attempts.add(retryAttempt);
    onProgress((
      jobId: jobs.single,
      stage: retry
          ? ExecutionStage.converting
          : ExecutionStage.downloadingVideo,
      bytes: retry ? null : 8388608,
      total: retry ? null : 16777216,
      speed: retry ? null : 2097152,
      secondsRemaining: retry ? null : 4,
      fraction: .5,
      conversion: retry
          ? (
              encoder: 'h264_qsv',
              gpu: 'Intel de teste',
              profile: PerformanceProfile.balanced,
              fps: 41.5,
              speed: 1.35,
              elapsedSeconds: 5,
              etaSeconds: 4,
            )
          : null,
    ));
    await _done.future;
    onChange();
    return [(stage: ExecutionStage.done, issue: null)];
  }
}

final class _DuringRunMetadata implements MetadataService {
  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  ) async => CatalogResult([
    (
      position: 1,
      video: VideoMetadata(
        id: link.videoId,
        title: 'Consulta durante a execução',
      ),
    ),
  ]);
}
