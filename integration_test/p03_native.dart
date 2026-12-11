import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/database_startup.dart';
import 'package:mediaflow/core/mediaflow_app.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/features/downloads/execution_controller.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/features/catalog/catalog_providers.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

final class _FixtureMetadata implements MetadataService {
  final requests = <QueryKind>[];

  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  ) async {
    requests.add(kind);
    return const CatalogResult(
      [
        (
          position: 1,
          video: VideoMetadata(
            id: 'aBcDeFg1234',
            title: 'Vídeo de teste A',
            channel: 'Canal Alfa',
          ),
        ),
        (
          position: 2,
          video: VideoMetadata(
            id: 'aBcDeFg1235',
            title: 'Vídeo de teste B',
            channel: 'Canal Beta',
          ),
        ),
        (
          position: 3,
          video: VideoMetadata(
            availability: Availability.unavailable,
            title: '[Private video]',
          ),
        ),
      ],
      playlistId: 'PL-fixture',
      title: 'Playlist de teste',
      knownCount: 3,
    );
  }
}

void registerP03NativeTests() {
  testWidgets(
    'consulta, resolve conflito, autoriza IDs e reabre a lista sem executar mídia',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'mediaflow-p03-native-',
      );
      addTearDown(() => root.delete(recursive: true));
      final database = File(p.join(root.path, 'data', 'mediaflow.db'));
      final destination = await Directory(
        p.join(root.path, 'destino'),
      ).create();
      final playlist = await Directory(
        p.join(destination.path, 'Playlist de teste'),
      ).create();
      final existing = File(p.join(playlist.path, 'Vídeo de teste A.mp4'));
      const original = 'fixture de conflito';
      await existing.writeAsString(original);
      final fixture = _FixtureMetadata();
      final execution = _RecordingExecution();
      final boundary = GlobalKey();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 920);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> mount() async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              infrastructureSettingsProvider.overrideWithValue(
                SqliteInfrastructureSettings(database.path),
              ),
              appearanceRepositoryProvider.overrideWithValue(
                FileAppearanceRepository(root),
              ),
              metadataServiceProvider.overrideWithValue(fixture),
              executionServiceProvider.overrideWithValue(execution),
              defaultCatalogDestinationProvider.overrideWith(
                (ref) async => null,
              ),
            ],
            child: RepaintBoundary(key: boundary, child: const MediaFlowApp()),
          ),
        );
        await tester.pumpAndSettle();
        final scope = ProviderScope.containerOf(
          tester.element(find.byType(MediaFlowApp)),
        );
        final status = await tester.runAsync(
          () => scope.read(databaseStartupProvider.future),
        );
        expect(status?.problem, isNull);
      }

      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      Future<void> enter(String label, String value) async {
        final finder = find.widgetWithText(TextField, label);
        await tester.ensureVisible(finder);
        await tester.enterText(finder, value);
        await tester.pumpAndSettle();
      }

      Future<void> capture(String file) async {
        final path =
            Platform.environment['MEDIAFLOW_P04R3_SCREENSHOTS'] ??
            Platform.environment['MEDIAFLOW_P04R2_SCREENSHOTS'] ??
            Platform.environment['MEDIAFLOW_P03_SCREENSHOTS'];
        if (path == null) return;
        await tester.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          try {
            final data = (await image.toByteData(
              format: ui.ImageByteFormat.png,
            ))!;
            await File(p.join(path, file)).writeAsBytes(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
              flush: true,
            );
          } finally {
            image.dispose();
          }
        });
      }

      await mount();
      await enter(
        'Link do YouTube',
        'https://youtu.be/aBcDeFg1234?list=PL-fixture',
      );
      await tap(find.text('Consultar'));
      expect(fixture.requests, isEmpty);
      expect(find.text('Apenas o vídeo'), findsOneWidget);
      await capture('link-misto.png');
      await tap(find.text('Playlist completa'));
      expect(fixture.requests, [QueryKind.playlist]);

      await tap(find.text('Marcar todos'));
      expect(find.text('2 selecionados'), findsOneWidget);
      await enter('Pesquisar por título ou canal', 'Canal Beta');
      expect(find.textContaining('Vídeo de teste A'), findsNothing);
      expect(find.textContaining('Vídeo de teste B'), findsOneWidget);
      expect(find.text('2 selecionados'), findsOneWidget);
      await capture('playlist-filtrada.png');
      await enter('Pesquisar por título ou canal', '');

      await tap(find.byTooltip('Opções globais'));
      await tap(
        find.widgetWithText(DropdownButtonFormField<VideoQuality>, 'Qualidade'),
      );
      await tap(find.text('Média (até 720p)').last);
      await capture('opcoes-globais.png');
      await tap(find.text('Aplicar opções'));

      await tap(find.text('Playlist de teste'));
      await tap(find.byTooltip('Ações de Vídeo de teste B'));
      await tap(find.text('Opções do item'));
      await tap(
        find.widgetWithText(
          DropdownButtonFormField<String>,
          'Formato de saída',
        ),
      );
      await tap(find.text('MP3').last);
      await tap(find.text('Aplicar opções'));
      await tap(find.byTooltip('Destino: Escolher pasta'));
      await enter('Pasta de destino', destination.path);
      await tap(find.text('Salvar destino'));

      final start = find.byKey(const ValueKey('workspace-start'));
      await tap(start);
      expect(find.text('Conflitos na seleção'), findsOneWidget);
      expect(
        find.textContaining('Já existe um arquivo com este nome'),
        findsWidgets,
      );
      expect(execution.runs, isEmpty);
      await tap(find.text('Voltar e ajustar'));
      final firstItem = find.widgetWithText(
        CheckboxListTile,
        'Vídeo de teste A',
      );
      await tap(firstItem);
      expect(find.text('Iniciar download (1)'), findsOneWidget);
      await tap(start);
      expect(find.byType(AlertDialog), findsNothing);
      expect(execution.runs, hasLength(1));
      expect(execution.runs.single, hasLength(1));

      await tap(firstItem);
      await tap(start);
      expect(find.text('Conflitos na seleção'), findsOneWidget);
      await tap(find.text('Resolver'));
      expect(find.text('Decisão de conflito'), findsOneWidget);
      expect(find.text('Substituir'), findsOneWidget);
      final alternative = find.widgetWithText(
        TextFormField,
        'Nome alternativo sem a extensão',
      );
      await tester.enterText(alternative, 'A alternativo');
      await tap(find.text('Renomear'));
      await tap(find.text('Iniciar itens elegíveis'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('1 adicionados'), findsOneWidget);
      expect(execution.runs, hasLength(2));

      Future<void> checkWorkspace() async {
        expect(find.text('Vídeo de teste A'), findsOneWidget);
        expect(find.text('Vídeo de teste B'), findsOneWidget);
        await tap(find.byTooltip('Ações de Vídeo de teste B'));
        expect(find.text('Iniciar tarefa'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }

      await checkWorkspace();
      await tap(find.byTooltip('Downloads'));
      expect(find.text('Biblioteca de downloads'), findsOneWidget);
      expect(find.text('Nenhum arquivo publicado.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await mount();
      await tap(find.text('Playlist de teste'));
      await checkWorkspace();
      expect(execution.runs, hasLength(2));
      final db = MediaDatabase.open(database);
      try {
        final rows = db.connection.select(
          'SELECT j.id, j.status, j.output_format, p.conflict, p.options '
          'FROM jobs j JOIN planned_jobs p ON p.job_id=j.id ORDER BY j.position',
        );
        expect(execution.runs, [
          [rows.last['id']],
          [rows.first['id']],
        ]);
        expect(rows.map((row) => row['status']), ['queued', 'queued']);
        expect(rows.map((row) => row['output_format']), ['mp4', 'mp3']);
        expect(rows.map((row) => row['conflict']), ['rename', 'none']);
        final outputPaths = [
          for (final row in rows)
            (jsonDecode(row['options'] as String) as Map)['file'] as String,
        ];
        expect(outputPaths, [
          p.join(destination.path, 'Playlist de teste', 'A alternativo.mp4'),
          p.join(destination.path, 'Playlist de teste', 'Vídeo de teste B.mp3'),
        ]);
        expect(
          (jsonDecode(rows.first['options'] as String) as Map)['quality'],
          'medium',
        );
        expect(
          db.connection
              .select('SELECT count(*) AS count FROM job_attempts')
              .single['count'],
          0,
        );
      } finally {
        db.close();
      }
      expect(await existing.readAsString(), original);
      expect(
        await playlist.list().map((entry) => p.basename(entry.path)).toList(),
        ['Vídeo de teste A.mp4'],
      );
      expect(fixture.requests, [QueryKind.playlist]);
    },
  );
}

final class _RecordingExecution implements ExecutionService {
  final runs = <List<int>>[];

  @override
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
  }) async {
    runs.add(jobs.toList());
    return const [];
  }
}
