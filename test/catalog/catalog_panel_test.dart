import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/domain/catalog/catalog_repository.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/catalog/youtube_link.dart';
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

Future<void> _open(WidgetTester tester, _Service service) => tester.pumpWidget(
  ProviderScope(
    overrides: [
      metadataServiceProvider.overrideWithValue(service),
      catalogRepositoryProvider.overrideWithValue(_Repository()),
      defaultCatalogDestinationProvider.overrideWith((ref) async => null),
    ],
    child: const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: CatalogPanel(preferPlaylist: true)),
      ),
    ),
  ),
);

void main() {
  testWidgets('escolhe a playlist de um link misto e cancela a consulta', (
    tester,
  ) async {
    final service = _Service();
    await _open(tester, service);
    await tester.enterText(
      find.byType(TextField),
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
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('Consulta cancelada.'), findsOneWidget);
  });

  testWidgets(
    'lista pesquisável preserva seleção e bloqueia item indisponível',
    (tester) async {
      final service = _Service();
      await _open(tester, service);
      await tester.enterText(
        find.byType(TextField),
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
