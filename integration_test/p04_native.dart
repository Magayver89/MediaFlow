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
import 'package:mediaflow/features/downloads/execution_controller.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

void registerP04NativeTests() {
  for (final retry in [false, true]) {
    testWidgets(
      retry
          ? 'Downloads exige confirmação do reprocessamento e exibe conversão'
          : 'Downloads exige confirmação e exibe progresso e resultado',
      (tester) async {
        final root = await Directory.systemTemp.createTemp('mediaflow-p04-ui-');
        addTearDown(() => root.delete(recursive: true));
        final service = _ExecutionFixture(retry);
        final settings = SqliteInfrastructureSettings(
          p.join(root.path, 'isolated.db'),
        );
        final boundary = GlobalKey();

        Future<void> mount() async {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                infrastructureSettingsProvider.overrideWithValue(settings),
                appearanceRepositoryProvider.overrideWithValue(
                  FileAppearanceRepository(root),
                ),
                executionServiceProvider.overrideWithValue(service),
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
          final rail = tester.widget<NavigationRail>(
            find.byType(NavigationRail),
          );
          await tester.tap(
            rail.extended
                ? find.text('Downloads').first
                : find.byTooltip('Downloads'),
          );
          await tester.pumpAndSettle();
          expect(find.text('Fila de downloads'), findsOneWidget);
        }

        Future<void> capture(String name) async {
          final directory =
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
          find.text(retry ? 'Converter novamente?' : 'Iniciar execução?'),
          findsOneWidget,
        );
        await capture(
          retry ? 'reprocessamento-confirmacao.png' : 'inicio-confirmacao.png',
        );
        await tester.tap(find.text('Voltar'));
        await tester.pumpAndSettle();
        expect(service.runs, isEmpty);

        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.tap(find.text(retry ? 'Converter' : 'Iniciar'));
        await tester.pumpAndSettle();
        expect(service.runs.single, [1]);
        expect(service.attempts.single, retry ? 7 : null);
        expect(
          find.textContaining(retry ? 'Convertendo' : 'Baixando vídeo'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Legendas pendentes para a P05'),
          findsOneWidget,
        );
        expect(find.textContaining('50% da etapa'), findsOneWidget);
        expect(find.textContaining('100%'), findsNothing);
        if (retry) {
          expect(find.textContaining('Falha ao converter'), findsNothing);
          expect(find.textContaining('MiB'), findsNothing);
        }
        await capture(
          retry ? 'reprocessamento-progresso.png' : 'download-progresso.png',
        );

        service.finish();
        await tester.pumpAndSettle();
        expect(find.textContaining('1 concluídos'), findsOneWidget);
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
      conversion: null,
    ));
    await _done.future;
    onChange();
    return [(stage: ExecutionStage.done, issue: null)];
  }
}
