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
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_authorized_queue.dart';
import 'package:mediaflow/data/sqlite/sqlite_catalog_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_workspace_repository.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/execution/authorized_queue.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/domain/execution/queue_limits.dart';
import 'package:mediaflow/features/catalog/catalog_panel.dart';
import 'package:mediaflow/features/catalog/catalog_providers.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/features/downloads/execution_controller.dart';
import 'package:mediaflow/features/downloads/downloads_page.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/services/execution/batch_scheduler.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

void registerP04NativeTests() {
  testWidgets('confere hierarquia e barra fixa nas três resoluções da P04-R4', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('mediaflow-p04r4-ui-');
    addTearDown(() => root.delete(recursive: true));
    final database = p.join(root.path, 'isolated.db');
    final catalog = SqliteCatalogRepository(database);
    final workspace = SqliteWorkspaceRepository(database);
    final appearance = FileAppearanceRepository(root);
    await appearance.save(AppearancePreference.dark);
    final boundary = GlobalKey();
    final directory =
        Platform.environment['MEDIAFLOW_P05_SCREENSHOTS'] ??
        Platform.environment['MEDIAFLOW_P04R4_SCREENSHOTS'];
    final queue = _QueueFixture();
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> capture(Size size, String name) async {
      expect(tester.takeException(), isNull);
      if (directory == null) return;
      final frame =
          await (boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      try {
        expect(
          (frame.width, frame.height),
          (size.width.toInt(), size.height.toInt()),
        );
        final bytes = (await frame.toByteData(format: ui.ImageByteFormat.png))!;
        await File(
          p.join(directory, '${frame.width}x${frame.height}-$name.png'),
        ).writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
          flush: true,
        );
      } finally {
        frame.dispose();
      }
    }

    const sizes = [Size(1024, 768), Size(1280, 720), Size(1920, 1080)];
    tester.view.physicalSize = sizes.first;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          infrastructureSettingsProvider.overrideWithValue(
            SqliteInfrastructureSettings(database),
          ),
          appearanceRepositoryProvider.overrideWithValue(appearance),
          executionTasksProvider.overrideWith(
            (ref) async =>
                queue.visible || queue.calls.isNotEmpty ? queue.tasks : [],
          ),
          executionServiceProvider.overrideWithValue(queue),
          defaultCatalogDestinationProvider.overrideWith((ref) async => null),
        ],
        child: RepaintBoundary(key: boundary, child: const MediaFlowApp()),
      ),
    );
    await tester.pumpAndSettle();
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      await capture(size, 'vazia-escuro');
    }
    for (final (position, name, id) in [
      (1, 'Aulas de fotografia', 'PL-foto'),
      (2, 'Aulas de fotografia', 'PL-foto-2'),
    ]) {
      await workspace.append(
        await catalog.saveMetadata(
          CatalogResult(
            [
              (
                position: 2,
                video: VideoMetadata(
                  id: 'alph0video$position',
                  title: 'Composição visual $position',
                  channel: 'Canal de teste',
                  durationMs: 846000,
                ),
              ),
              (
                position: 1,
                video: VideoMetadata(
                  id: 'alph1video$position',
                  title: 'Luz e enquadramento $position',
                  channel: 'Canal de teste',
                  durationMs: 612000,
                ),
              ),
            ],
            playlistId: id,
            title: name,
          ),
        ),
      );
    }
    await workspace.append(
      await catalog.saveMetadata(
        const CatalogResult([
          (
            position: 1,
            video: VideoMetadata(
              id: 'Beta000test',
              title: 'Vídeo individual de teste',
              durationMs: 211000,
            ),
          ),
        ]),
      ),
    );
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(MediaFlowApp)),
    );
    scope.invalidate(workspaceProvider);
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('workspace-group-PL-foto'));
    final second = find.byKey(const ValueKey('workspace-group-PL-foto-2'));
    final firstTitle = find.descendant(
      of: first,
      matching: find.text('Aulas de fotografia'),
    );
    final firstCheck = find.descendant(
      of: first,
      matching: find.byType(Checkbox),
    );
    final start = find.byKey(const ValueKey('workspace-start'));
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      expect(find.text('Vídeos individuais'), findsOneWidget);
      expect(find.text('Composição visual 1'), findsNothing);
      await capture(size, 'grupos-recolhidos-escuro');
      await tap(firstCheck);
      expect(tester.widget<Checkbox>(firstCheck).value, isTrue);
      expect(find.text('Composição visual 1'), findsNothing);
      await tap(firstTitle);
      expect(find.text('Composição visual 1'), findsOneWidget);
      expect(find.text('Composição visual 2'), findsNothing);
      await capture(size, 'grupo-expandido-escuro');
      await tap(find.widgetWithText(CheckboxListTile, 'Composição visual 1'));
      expect(tester.widget<Checkbox>(firstCheck).value, isNull);
      expect(tester.getRect(start).bottom, greaterThan(size.height - 25));
      await capture(size, 'selecao-parcial-escuro');
      await tap(find.byTooltip('Opções globais'));
      final format = find.widgetWithText(
        DropdownButtonFormField<String>,
        'Formato de saída',
      );
      await tap(format);
      await tap(find.text('Original — sem conversão').last);
      final explanation = find.textContaining(
        'Preserva os codecs disponibilizados',
      );
      final quality = find.widgetWithText(
        DropdownButtonFormField<VideoQuality>,
        'Qualidade',
      );
      expect(
        tester.getTopLeft(quality).dy - tester.getBottomLeft(explanation).dy,
        inInclusiveRange(12, 16),
      );
      await capture(size, 'formato-original-escuro');
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tap(find.byTooltip('Downloads'));
      expect(find.text('Biblioteca de downloads'), findsOneWidget);
      await capture(size, 'biblioteca-escuro');
      await tap(find.byTooltip('Início'));
      expect(find.text('Composição visual 1'), findsOneWidget);
      await tap(find.byTooltip('Tema'));
      await tap(find.text('Claro'));
      await capture(size, 'selecao-parcial-claro');
      await tap(find.byTooltip('Tema'));
      await tap(find.text('Escuro'));
      await tap(firstTitle);
      await tap(find.text('Desmarcar todos'));
    }
    await tap(find.byTooltip('Opções globais'));
    await tap(find.widgetWithText(SwitchListTile, 'Legendas'));
    expect(find.text('Formato da legenda'), findsOneWidget);
    expect(find.text('Destino da legenda'), findsOneWidget);
    await capture(sizes.last, 'p05-opcoes-legenda');
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await tap(find.byTooltip('Configurações'));
    await tap(find.text('Desempenho e conversão'));
    await tester.ensureVisible(find.text('Downloads simultâneos'));
    await tester.pumpAndSettle();
    expect(find.text('Conversões simultâneas'), findsOneWidget);
    await capture(sizes.last, 'p05-configuracoes-concorrencia');
    await tap(find.byTooltip('Início'));
    await tap(find.byTooltip('Tema'));
    await tap(find.text('Sistema'));
    await capture(sizes.last, 'p05-tema-sistema');
    await tap(find.byTooltip('Tema'));
    await tap(find.text('Escuro'));
    queue.visible = true;
    scope.invalidate(executionTasksProvider);
    scope.invalidate(pendingBatchesProvider);
    scope.invalidate(queueGroupsProvider);
    scope.invalidate(queueOverviewProvider);
    await tester.pumpAndSettle();
    expect(queue.calls, isEmpty);
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.text('Continuar fila'), findsOneWidget);
      expect(find.textContaining('50 na fila'), findsWidgets);
      expect(find.text(ExecutionIssue.authentication.label), findsOneWidget);
      await capture(size, 'fila-interrompida');
    }
    await tap(find.text('Continuar fila'));
    expect(queue.calls.single, List.generate(50, (index) => index + 1));
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.textContaining('49 na fila'), findsWidgets);
      expect(find.text('Continuar fila'), findsNothing);
      final progress = tester
          .widgetList<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          )
          .where((bar) => (bar.semanticsLabel ?? '').startsWith('Progresso '));
      expect(progress, hasLength(2));
      expect(progress.map((bar) => bar.value), everyElement(0.0));
      await capture(size, 'fila-sequencial');
    }
    queue.succeeded = 20;
    queue.emitWorkers(5);
    scope.invalidate(queueGroupsProvider);
    scope.invalidate(queueOverviewProvider);
    scope.invalidate(executionTasksProvider);
    for (final size in sizes) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.text('40%'), findsOneWidget);
      expect(find.textContaining('5 baixando vídeo'), findsWidgets);
      expect(find.textContaining('25 na fila'), findsWidgets);
      await tester.ensureVisible(
        find.byKey(ValueKey('workspace-group-${_QueueFixture.title}')),
      );
      await tester.pumpAndSettle();
      await capture(size, 'p05-cinco-downloads');
    }
    final search = find.widgetWithText(
      TextField,
      'Pesquisar por título ou canal',
    );
    await tester.enterText(search, 'Vídeo sintético 7');
    await tester.pumpAndSettle();
    expect(find.text('40%'), findsOneWidget);
    expect(find.textContaining('25 na fila'), findsWidgets);
    await capture(sizes.last, 'p05-lote-filtrado');
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    await tap(find.text('Pausar'));
    expect(queue.control?.command, BatchCommand.pause);
    expect(find.text('Pausando…'), findsOneWidget);
    await capture(sizes.last, 'p05-pausando');
    queue.release.complete();
    await tester.pumpAndSettle();
    expect(find.text(ExecutionIssue.paused.label), findsOneWidget);
    expect(find.text('40%'), findsOneWidget);
    await capture(sizes.last, 'p05-pausado');
    await tap(find.text('Continuar fila'));
    await tap(find.text('Pausar'));
    await tap(find.text('Parar'));
    expect(queue.control?.command, BatchCommand.stop);
    expect(find.text('Parando…'), findsOneWidget);
    await capture(sizes.last, 'p05-parando');
    queue.release.complete();
    await tester.pumpAndSettle();
    expect(find.text('Continuar fila'), findsOneWidget);
    await capture(sizes.last, 'p05-parado');
    await tap(find.text('Continuar fila'));
    queue.complete();
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    await capture(sizes.last, 'p05-concluido');
  });

  for (final retry in [false, true]) {
    testWidgets(
      retry
          ? 'Início exige confirmação do reprocessamento e exibe conversão'
          : 'Início inicia tarefa diretamente e exibe progresso e resultado',
      (tester) async {
        final root = await Directory.systemTemp.createTemp('mediaflow-p04-ui-');
        addTearDown(() => root.delete(recursive: true));
        final service = _ExecutionFixture(retry);
        final settings = SqliteInfrastructureSettings(
          p.join(root.path, 'isolated.db'),
        );
        final queue = SqliteAuthorizedQueue(settings.location);
        if (!retry) {
          final store = MediaDatabase.open(File(settings.location));
          try {
            store.connection.execute(
              "INSERT INTO videos(youtube_id,title) VALUES ('aBcDeFg1234','Clipe de teste')",
            );
            final target = p.join(root.path, 'Clipe de teste.mp4');
            store.connection.execute(
              '''
              INSERT INTO jobs(id,youtube_id,output_profile,output_format,quality,
                destination,destination_key,status,created_at,updated_at)
              VALUES (1,'aBcDeFg1234','mp4:low','mp4','low',?,?,'queued',1,1)
            ''',
              [root.path, root.path.toLowerCase()],
            );
            store.connection.execute(
              '''
              INSERT INTO planned_jobs(job_id,file_key,folder_key,options,conflict,original_title)
              VALUES (1,?,?,'{}','none','Clipe de teste')
            ''',
              [target.toLowerCase(), root.path.toLowerCase()],
            );
          } finally {
            store.close();
          }
        }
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
                queueGroupsProvider.overrideWith((ref) => queue.latestGroups()),
                queueOverviewProvider.overrideWith(
                  (ref, id) => queue.overview(id: id),
                ),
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
                      mode: 'mp4',
                      videoCodec: 'h264',
                      audioCodec: 'aac',
                      encoder: 'libx264',
                      streamCopy: false,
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
              Platform.environment['MEDIAFLOW_P05_SCREENSHOTS'] ??
              Platform.environment['MEDIAFLOW_P04R3_SCREENSHOTS'] ??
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
        Future<void> details() async {
          if (find.byTooltip('Ações de Clipe de teste').evaluate().isEmpty) {
            await tester.tap(find.text('Vídeos individuais'));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.byTooltip('Ações de Clipe de teste'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Ver detalhes'));
          await tester.pumpAndSettle();
        }

        final button = find.text(
          retry ? 'Tentar converter novamente' : 'Iniciar tarefa',
        );
        if (retry) {
          await details();
        } else {
          await tester.tap(find.text('Vídeos individuais'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Ações de Clipe de teste'));
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        if (retry) {
          expect(service.runs, isEmpty);
          expect(find.text('Converter novamente?'), findsOneWidget);
          await capture('reprocessamento-confirmacao.png');
          await tester.tap(find.text('Voltar'));
          await tester.pumpAndSettle();
          expect(service.runs, isEmpty);
          await details();
          await tester.tap(button);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Converter'));
          await tester.pumpAndSettle();
        }
        expect(find.byType(AlertDialog), findsNothing);
        expect(service.runs.single, [1]);
        expect(service.attempts.single, retry ? 7 : null);
        expect(
          find.textContaining(retry ? 'Convertendo' : 'Baixando vídeo'),
          findsWidgets,
        );
        await tester.tap(find.text('Vídeos individuais'));
        await tester.pumpAndSettle();
        final activeGroup = find.byKey(
          const ValueKey('workspace-group-individual'),
        );
        expect(
          find.descendant(
            of: activeGroup,
            matching: find.byType(LinearProgressIndicator),
          ),
          retry ? findsNothing : findsOneWidget,
        );
        expect(find.text('Clipe de teste'), findsNothing);
        for (final size in [
          const Size(1024, 768),
          const Size(1280, 720),
          const Size(1920, 1080),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await capture(
            '${size.width.toInt()}x${size.height.toInt()}-${retry ? "conversao" : "download"}.png',
          );
        }
        tester.view.physicalSize = const Size(1200, 900);
        await tester.pumpAndSettle();
        await details();
        expect(find.textContaining('Legendas solicitadas'), findsOneWidget);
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

        await tester.tap(find.text('Fechar'));
        await tester.pumpAndSettle();
        if (!retry) {
          await tester.tap(find.text('Limpar lista'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Limpar lista'));
          await tester.pumpAndSettle();
          expect(service.signal?.isCancelled, isFalse);
          await tester.tap(find.byTooltip('Downloads'));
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
          await tester.tap(find.byTooltip('Início'));
          await tester.pumpAndSettle();
          expect(service.signal?.isCancelled, isFalse);
          await tester.enterText(
            find.widgetWithText(TextField, 'Link do YouTube'),
            'https://youtu.be/aBcDeFg4321',
          );
          await tester.tap(find.text('Consultar'));
          await tester.pumpAndSettle();
          expect(find.textContaining('1 novos na lista'), findsOneWidget);
          expect(service.runs, hasLength(1));
          final cancel = find.text('Parar');
          await tester.tap(cancel);
          await tester.pump();
          expect(service.signal?.isCancelled, isTrue);
        }
        service.finish();
        await tester.pumpAndSettle();
        await details();
        expect(find.textContaining('480p efetivos'), findsOneWidget);
        expect(find.text('Arquivo publicado'), findsOneWidget);
        expect(button, findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await mount();
        expect(service.runs, hasLength(1));
        await details();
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

  ExecutionTask get task => taskFor(1);

  ExecutionTask taskFor(int id, {String? playlist, ExecutionStage? stage}) => (
    id: id,
    title: playlist == null ? 'Clipe de teste' : 'Vídeo sintético $id',
    playlistId: playlist,
    playlistTitle: playlist,
    position: playlist == null ? null : id,
    channel: null,
    durationMs: null,
    profile: 'MP4 · Baixa',
    plannedPath: r'D:\Validação\Clipe de teste.mp4',
    publishedPath: _done.isCompleted
        ? r'D:\Validação\Clipe de teste.mp4'
        : null,
    stagingPath: null,
    height: _done.isCompleted ? 480 : null,
    bitrate: null,
    stage:
        stage ??
        (_done.isCompleted
            ? ExecutionStage.done
            : retry
            ? ExecutionStage.failed
            : ExecutionStage.waiting),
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

final class _QueueFixture implements ControlledExecutionService {
  bool visible = false;
  int succeeded = 0;
  BatchControl? control;
  void Function(ExecutionProgress)? _progress;
  static const title = 'Playlist com 50 vídeos';
  var release = Completer<void>();
  final calls = <List<int>>[];
  ExecutionIssue? issue = ExecutionIssue.authentication;
  List<ExecutionTask> get tasks => List.generate(
    50,
    (index) => _ExecutionFixture(false).taskFor(
      index + 1,
      playlist: title,
      stage: index >= 50 - succeeded
          ? ExecutionStage.done
          : ExecutionStage.waiting,
    ),
  );

  @override
  Future<bool> recover() async => true;

  @override
  Future<int?> releaseItem(int job) async => null;

  @override
  Future<void> cancelPending(int job) async {}

  @override
  Future<List<QueueGroup>> latestGroups() async => visible || calls.isNotEmpty
      ? [
          (
            batchId: 1,
            playlistId: title,
            title: title,
            total: 50,
            succeeded: succeeded,
            jobs: Set<int>.from(List.generate(50, (i) => i + 1)),
          ),
        ]
      : [];

  @override
  Future<QueueOverview?> overview({int? id}) async {
    final groups = await latestGroups();
    return groups.isEmpty
        ? null
        : (
            id: 1,
            groups: groups,
            configured: const QueueLimits(downloads: 5),
            effective: const QueueLimits(downloads: 5),
            retryNotBefore: null,
          );
  }

  @override
  Future<List<AuthorizedBatch>> pendingBatches() async => visible
      ? [
          (
            id: 1,
            pending: List.generate(50 - succeeded, (index) => index + 1),
            keepOriginal: false,
            conversion: const ConversionPreferences(),
            issue: issue,
          ),
        ]
      : [];

  @override
  Future<List<ExecutionResult>> resume(
    int batchId,
    ProcessCancellation cancellation, {
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    BatchControl? control,
    Set<int>? only,
  }) async {
    expect(batchId, 1);
    final startingSuccesses = succeeded;
    calls.add(List.generate(50 - startingSuccesses, (index) => index + 1));
    visible = false;
    this.control = control;
    _progress = onProgress;
    emitWorkers(1);
    await release.future;
    if (control?.command != null) {
      visible = true;
      issue = control?.command == BatchCommand.stop
          ? ExecutionIssue.stopped
          : ExecutionIssue.paused;
      release = Completer<void>();
      onChange();
      return List.filled(succeeded - startingSuccesses, const (
        stage: ExecutionStage.done,
        issue: null,
      ));
    }
    onChange();
    return List.filled(succeeded - startingSuccesses, const (
      stage: ExecutionStage.done,
      issue: null,
    ));
  }

  void complete() {
    succeeded = 50;
    release.complete();
  }

  void emitWorkers(int count) {
    for (var id = 1; id <= count; id++) {
      _progress?.call((
        jobId: id,
        stage: ExecutionStage.downloadingVideo,
        bytes: 50,
        total: 100,
        speed: 10,
        secondsRemaining: 5,
        fraction: id * .13,
        conversion: null,
      ));
    }
  }

  @override
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
    BatchControl? control,
  }) =>
      throw StateError('A fila sintética exige a ação explícita de continuar.');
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
