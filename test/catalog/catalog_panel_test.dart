import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/catalog/catalog_repository.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
import 'package:mediaflow/domain/catalog/workspace.dart';
import 'package:mediaflow/features/downloads/execution_controller.dart';
import 'package:mediaflow/features/catalog/catalog_panel.dart';
import 'package:mediaflow/features/catalog/catalog_providers.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/process/process_runner.dart';

final class _Service implements MetadataService {
  QueryKind? selectedKind;
  final answer = Completer<CatalogResult>();
  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  ) {
    selectedKind = kind;
    final unsubscribe = cancellation.listen(() {
      if (!answer.isCompleted) {
        answer.completeError(const QueryFailure(QueryProblem.cancelled));
      }
    });
    return answer.future.whenComplete(unsubscribe);
  }
}

final class _Repository implements CatalogRepository {
  @override
  Future<CatalogResult> saveMetadata(CatalogResult result) async => result;
  @override
  Future<PlanningRecords> planningRecords(Set<String> ids) =>
      throw UnimplementedError();
  @override
  Future<List<QueuedPlan>> queued() async => [];
  @override
  Future<QueueResult> register(
    PlanningRequest request,
    List<PlannedItem> plans,
  ) => throw UnimplementedError();
}

final class _Workspace implements WorkspaceRepository {
  final rows = <WorkspaceRow>[];

  @override
  Future<WorkspaceSnapshot> load() async => WorkspaceSnapshot(
    (destination: '', output: OutputOptions(), keepOriginal: false),
    rows.toList(),
    {},
    {},
  );

  @override
  Future<int> append(CatalogResult result) async {
    for (final item in result.items) {
      rows.add((
        id: rows.length + 1,
        position: item.position,
        video: item.video,
        playlistId: result.playlistId,
        playlistTitle: result.title,
        jobId: null,
        selected: false,
        output: null,
        destination: null,
        decision: null,
        reuse: false,
      ));
    }
    return result.items.length;
  }

  @override
  Future<void> select(Set<int> selected) async {
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      rows[index] = (
        id: row.id,
        position: row.position,
        video: row.video,
        playlistId: row.playlistId,
        playlistTitle: row.playlistTitle,
        jobId: row.jobId,
        selected: selected.contains(row.id),
        output: row.output,
        destination: row.destination,
        decision: row.decision,
        reuse: row.reuse,
      );
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(WidgetTester tester, _Service service) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        metadataServiceProvider.overrideWithValue(service),
        catalogRepositoryProvider.overrideWithValue(_Repository()),
        workspaceRepositoryProvider.overrideWithValue(_Workspace()),
        executionTasksProvider.overrideWith((ref) async => []),
        defaultCatalogDestinationProvider.overrideWith((ref) async => null),
      ],
      child: const MaterialApp(home: Scaffold(body: CatalogPanel())),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('escolhe a playlist de um link misto e cancela a consulta', (
    tester,
  ) async {
    final service = _Service();
    await _open(tester, service);
    await tester.enterText(
      find.widgetWithText(TextField, 'Link do YouTube'),
      'https://youtu.be/aBcDeFg1234?list=PL-fixture',
    );
    await tester.tap(find.text('Consultar'));
    await tester.pumpAndSettle();
    expect(find.text('Apenas o vídeo'), findsOneWidget);
    expect(service.selectedKind, isNull);
    await tester.tap(find.text('Playlist completa'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(service.selectedKind, QueryKind.playlist);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.byTooltip('Cancelar consulta'));
    await tester.pumpAndSettle();
    expect(find.text('Consulta cancelada.'), findsOneWidget);
  });

  testWidgets(
    'lista pesquisável preserva seleção e bloqueia item indisponível',
    (tester) async {
      final service = _Service();
      await _open(tester, service);
      await tester.enterText(
        find.widgetWithText(TextField, 'Link do YouTube'),
        'https://youtube.com/playlist?list=PL-fixture',
      );
      await tester.tap(find.text('Consultar'));
      await tester.pump();
      service.answer.complete(
        const CatalogResult(
          [
            (
              position: 1,
              video: VideoMetadata(
                id: 'aBcDeFg1234',
                title: 'Vídeo Alfa',
                channel: 'Canal Um',
              ),
            ),
            (
              position: 2,
              video: VideoMetadata(
                id: 'aBcDeFg1235',
                title: 'Vídeo Beta',
                channel: 'Canal Dois',
              ),
            ),
            (
              position: 3,
              video: VideoMetadata(
                title: 'Vídeo privado',
                availability: Availability.unavailable,
              ),
            ),
          ],
          playlistId: 'PL-fixture',
          title: 'Playlist de teste',
          knownCount: 3,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Controles de seleção'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Marcar todos'));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 selecionados'), findsOneWidget);
      final field = find.widgetWithText(
        TextField,
        'Pesquisar por título ou canal',
      );
      await tester.enterText(field, 'canal dois');
      await tester.pumpAndSettle();
      expect(find.textContaining('Vídeo Alfa'), findsNothing);
      expect(find.textContaining('Vídeo Beta'), findsOneWidget);
      expect(find.textContaining('2 selecionados'), findsOneWidget);
      await tester.enterText(field, 'privado');
      await tester.pumpAndSettle();
      final item = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(item.onChanged, isNull);
    },
  );
}
