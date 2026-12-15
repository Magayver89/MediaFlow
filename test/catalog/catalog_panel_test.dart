import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/domain/catalog/catalog_repository.dart';
import 'package:mediaflow/domain/catalog/artifact_validation.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/services/catalog/download_planner.dart';
import 'package:mediaflow/services/catalog/local_media_validation.dart';
import 'package:mediaflow/services/catalog/windows_planning_paths.dart';
import 'package:mediaflow/services/execution/execution_pipeline.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/native_output.dart';
import 'package:mediaflow/domain/persistence/job_repository.dart';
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

final class _OriginalFixture implements MetadataService {
  final ids = <String>[];
  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  ) async {
    final id = link.videoId!;
    ids.add(id);
    if (id == 'aBcDeFg1234') {
      throw const QueryFailure(QueryProblem.videoUnavailable);
    }
    if (id == 'aBcDeFg1235') {
      throw const QueryFailure(QueryProblem.rateLimit);
    }
    return CatalogResult([
      (
        position: 1,
        video: VideoMetadata(
          id: id,
          native: NativeCatalog.fromYoutube([
            {
              'format_id': '18',
              'ext': 'mp4',
              'vcodec': 'h264',
              'acodec': 'aac',
              'height': 360,
              'protocol': 'https',
            },
          ]),
        ),
      ),
    ]);
  }
}

final class _MultipleFixture implements MetadataService {
  final urls = <Uri>[];

  @override
  Future<CatalogResult> query(
    YoutubeLink link,
    QueryKind kind,
    ProcessCancellation cancellation,
  ) async {
    urls.add(link.target(kind));
    if (link.videoId == 'aBcDeFg1235') {
      throw const QueryFailure(QueryProblem.rateLimit);
    }
    if (link.videoId == 'aBcDeFg1236') {
      throw const QueryFailure(QueryProblem.providerLimit);
    }
    return CatalogResult(
      [
        (
          position: 1,
          video: VideoMetadata(
            id: link.videoId ?? 'aBcDeFg1238',
            title: 'Item sintético',
          ),
        ),
      ],
      playlistId: kind == QueryKind.playlist ? link.playlistId : null,
      title: 'Grupo sintético',
    );
  }
}

final class _Repository implements BatchCatalogRepository {
  _Repository({this.history = const [], this.active = const []});
  final List<PlannedHistory> history;
  final List<ActiveReservation> active;
  @override
  Future<CatalogResult> saveMetadata(CatalogResult result) async => result;
  @override
  Future<PlanningRecords> planningRecords(Set<String> ids) async =>
      (history: history, active: active, folders: <FolderReservation>[]);
  @override
  Future<List<QueuedPlan>> queued() async => [];
  @override
  Future<QueueResult> register(
    PlanningRequest request,
    List<PlannedItem> plans,
  ) => throw UnimplementedError();

  @override
  Future<BatchRegistration> registerBatch(List<ReviewedGroup> groups) async {
    final jobs = {
      for (final group in groups)
        for (final plan in group.plans)
          if (registrable(plan.state)) plan.item.position: plan.item.position,
    };
    return (summary: (added: jobs.length, ignored: 0, blocked: 0), jobs: jobs);
  }
}

final class _Workspace implements WorkspaceRepository {
  final rows = <WorkspaceRow>[];
  final hiddenJobs = <int>{};
  final registeredJobs = <int>{};
  var output = OutputOptions();

  @override
  Future<WorkspaceSnapshot> load() async => WorkspaceSnapshot(
    (destination: '', output: output, keepOriginal: false),
    rows.toList(),
    {},
    hiddenJobs.toSet(),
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
      rows[index] = _with(row, selected: selected.contains(row.id));
    }
  }

  @override
  Future<void> updateVideo(VideoMetadata video) async {
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      if (row.video.id == video.id) {
        rows[index] = _with(row, video: video.withPrevious(row.video));
      }
    }
  }

  WorkspaceRow _with(
    WorkspaceRow row, {
    bool? selected,
    VideoMetadata? video,
  }) => (
    id: row.id,
    position: row.position,
    video: video ?? row.video,
    playlistId: row.playlistId,
    playlistTitle: row.playlistTitle,
    jobId: row.jobId,
    selected: selected ?? row.selected,
    output: row.output,
    destination: row.destination,
    decision: row.decision,
    reuse: row.reuse,
  );

  @override
  Future<WorkspaceRemoval> remove({
    int? rowId,
    int? jobId,
    ({String? playlistId})? group,
    Set<int> authorized = const {},
  }) async {
    final hidden = registeredJobs.difference(authorized);
    final removed = rows.length + hidden.difference(hiddenJobs).length;
    rows.clear();
    hiddenJobs.addAll(hidden);
    return (removed: removed, protected: authorized.length);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(
  WidgetTester tester,
  MetadataService service, {
  _Workspace? workspace,
  List<ExecutionTask> tasks = const [],
  _Repository? repository,
  ExecutionService? execution,
  bool destinationConfigured = true,
}) async {
  final catalog = repository ?? _Repository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        metadataServiceProvider.overrideWithValue(service),
        catalogRepositoryProvider.overrideWithValue(catalog),
        workspaceRepositoryProvider.overrideWithValue(
          workspace ?? _Workspace(),
        ),
        executionTasksProvider.overrideWith((ref) async => tasks),
        pendingBatchesProvider.overrideWith((ref) async => []),
        queueGroupsProvider.overrideWith((ref) async => []),
        queueOverviewProvider.overrideWith((ref, id) async => null),
        defaultCatalogDestinationProvider.overrideWith(
          (ref) async =>
              destinationConfigured ? WindowsPath.parse(r'C:\Validação') : null,
        ),
        downloadPlannerProvider.overrideWithValue(
          DownloadPlanner(catalog, const _Paths(), const _ValidFile()),
        ),
        if (execution != null)
          executionServiceProvider.overrideWithValue(execution),
      ],
      child: const MaterialApp(home: Scaffold(body: CatalogPanel())),
    ),
  );
  await tester.pumpAndSettle();
}

ExecutionTask _task(
  int id, {
  ExecutionStage stage = ExecutionStage.waiting,
  bool reconcile = false,
  String? playlist,
}) => (
  id: id,
  title: 'Tarefa $id',
  playlistId: playlist,
  playlistTitle: playlist,
  position: playlist == null ? null : id,
  channel: null,
  durationMs: null,
  profile: 'MP4 · Original',
  stage: stage,
  plannedPath: null,
  publishedPath: null,
  stagingPath: null,
  height: null,
  bitrate: null,
  issue: null,
  detail: null,
  warnings: const [],
  runnable: stage == ExecutionStage.waiting,
  subtitlesPending: false,
  retryAttempt: null,
  encoder: null,
  device: null,
  requiresReconciliation: reconcile,
);

const _startKey = ValueKey('workspace-start');
Finder _checkbox(String title) => find.widgetWithText(CheckboxListTile, title);

final class _Execution implements ExecutionService {
  final batches = <List<int>>[];
  @override
  Future<List<ExecutionResult>> run(
    List<int> jobs,
    ProcessCancellation cancellation, {
    required bool keepOriginal,
    required void Function(ExecutionProgress) onProgress,
    required void Function() onChange,
    int? retryAttempt,
  }) async {
    batches.add(jobs.toList());
    return const [(stage: ExecutionStage.done, issue: null)];
  }
}

final class _Paths implements PlanningPaths {
  const _Paths();
  @override
  Future<(WindowsPath, String)> directory(
    WindowsPath root,
    String? folder,
  ) async => (root, root.identity);

  @override
  Future<PlannedPath> file(
    WindowsPath root,
    String? folder,
    String stem,
    String extension, {
    bool explicit = false,
  }) async {
    final target = WindowsPath.parse('${root.value}\\$stem.$extension');
    return (
      directory: root,
      file: target,
      directoryKey: root.identity,
      fileKey: target.identity,
      physicalFileKey: null,
      fileExists: false,
      adjusted: false,
    );
  }
}

final class _ValidFile implements MediaValidation {
  const _ValidFile();
  @override
  Future<ArtifactValidity> verify(PlannedHistory history) async =>
      ArtifactValidity.valid;
}

void main() {
  testWidgets(
    'consulta múltipla exige revisão e escopo, preserva sucessos e para no bloqueio',
    (tester) async {
      final service = _MultipleFixture();
      final execution = _Execution();
      final workspace = _Workspace();
      await workspace.append(
        const CatalogResult([
          (
            position: 1,
            video: VideoMetadata(id: 'aBcDeFg1239', title: 'Seleção anterior'),
          ),
        ]),
      );
      await workspace.select({1});
      await _open(tester, service, workspace: workspace, execution: execution);
      await tester.tap(find.text('Vários links'));
      await tester.pumpAndSettle();
      final field = find.widgetWithText(TextField, 'Links do YouTube');
      await tester.enterText(
        field,
        'https://youtu.be/aBcDeFg1234?list=PL123\n'
        'https://youtu.be/aBcDeFg1235\n'
        'https://www.youtube.com/watch?v=aBcDeFg1235&si=sintetico\n'
        'https://youtu.be/aBcDeFg1236\n'
        'https://youtu.be/aBcDeFg1237\ninválido',
      );
      await tester.tap(find.text('Revisar links'));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(
        FilledButton,
        'Consultar selecionados',
      );
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(service.urls, isEmpty);
      await tester.ensureVisible(find.text('Escopo da consulta'));
      await tester.tap(find.text('Escopo da consulta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Playlist completa').last);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(service.urls.map((url) => url.queryParameters.values.single), [
        'PL123',
        'aBcDeFg1235',
        'aBcDeFg1236',
      ]);
      expect(workspace.rows.first.selected, isTrue);
      expect(workspace.rows.last.playlistId, 'PL123');
      expect(execution.batches, isEmpty);
      expect(
        find.textContaining('1 consulta concluída · 2 falhas'),
        findsOneWidget,
      );
    },
  );

  testWidgets('editar invalida revisão e Esc cancela sem consultar', (
    tester,
  ) async {
    final service = _MultipleFixture();
    await _open(tester, service, execution: _Execution());
    await tester.tap(find.text('Vários links'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Links do YouTube');
    await tester.enterText(field, 'https://youtu.be/aBcDeFg1234');
    await tester.tap(find.text('Revisar links'));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, 'Consultar selecionados');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.enterText(field, 'https://youtu.be/aBcDeFg1235');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(confirm, findsNothing);
    expect(service.urls, isEmpty);
  });

  testWidgets('duração conhecida inclui seleção recolhida e filtrada', (
    tester,
  ) async {
    final work = _Workspace();
    await work.append(
      const CatalogResult(
        [
          (
            position: 1,
            video: VideoMetadata(
              id: 'aBcDeFg1234',
              title: 'Primeiro',
              durationMs: 5700000,
            ),
          ),
          (
            position: 2,
            video: VideoMetadata(id: 'aBcDeFg1235', title: 'Segundo'),
          ),
        ],
        playlistId: 'PL123',
        title: 'Playlist sintética',
      ),
    );
    await work.select({1, 2});
    await _open(tester, _MultipleFixture(), workspace: work);
    expect(
      find.textContaining('1h 35min de duração conhecida · 1 sem duração'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Pesquisar por título ou canal'),
      'filtro sem correspondência',
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('1h 35min de duração conhecida · 1 sem duração'),
      findsOneWidget,
    );
  });

  testWidgets(
    'falha individual na consulta Original deixa os outros itens elegíveis',
    (tester) async {
      final work = _Workspace()
        ..output = OutputOptions(
          profile: const OutputProfile.original(VideoQuality.low),
        );
      await work.append(
        const CatalogResult(
          [
            (
              position: 1,
              video: VideoMetadata(id: 'aBcDeFg1234', title: 'Indisponível'),
            ),
            (
              position: 2,
              video: VideoMetadata(id: 'aBcDeFg1235', title: 'Limitado'),
            ),
            (
              position: 3,
              video: VideoMetadata(id: 'aBcDeFg1236', title: 'Disponível'),
            ),
          ],
          playlistId: 'PL-original',
          title: 'Aulas',
        ),
      );
      final service = _OriginalFixture();
      final execution = _Execution();
      await _open(tester, service, workspace: work, execution: execution);
      await tester.tap(find.text('Marcar todos'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_startKey));
      await tester.pumpAndSettle();
      expect(service.ids, ['aBcDeFg1234', 'aBcDeFg1235', 'aBcDeFg1236']);
      expect(execution.batches, [
        [3],
      ]);
      expect(work.rows.first.video.availability, Availability.unavailable);
      expect(work.rows[1].video.availability, Availability.unknown);
      expect(find.textContaining('2 bloqueados'), findsOneWidget);
    },
  );
  for (final count in [50, 63]) {
    testWidgets('autoriza $count tarefas recolhidas com um clique', (
      tester,
    ) async {
      final execution = _Execution();
      await _open(
        tester,
        _Service(),
        tasks: [for (var n = 1; n <= count; n++) _task(n, playlist: 'Aulas')],
        execution: execution,
      );
      expect(find.text('Tarefa 1'), findsNothing);
      await tester.tap(find.text('Marcar todos'));
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download ($count)'), findsOneWidget);
      await tester.tap(find.byKey(_startKey));
      await tester.tap(find.byKey(_startKey));
      await tester.pumpAndSettle();
      expect(execution.batches.single, [for (var n = 1; n <= count; n++) n]);
    });
  }
  testWidgets('flexiona os contadores por grupo e na barra inferior', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1024, 768));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _open(
      tester,
      _Service(),
      tasks: [
        _task(1, playlist: 'Singular'),
        _task(2, playlist: 'Plural'),
        _task(3, playlist: 'Plural'),
        _task(4, playlist: 'Plural', stage: ExecutionStage.done),
        _task(5, playlist: 'Plural', stage: ExecutionStage.done),
        _task(6, playlist: 'Concluídas', stage: ExecutionStage.done),
      ],
    );
    final singular = find.byKey(const ValueKey('workspace-group-Singular'));
    await tester.tap(
      find.descendant(of: singular, matching: find.byType(Checkbox)),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('1 vídeo · 1 selecionado · 1 aguardando autorização'),
      findsOneWidget,
    );
    expect(find.text('1 selecionado'), findsOneWidget);
    expect(find.text('1 vídeo · 0 selecionados · 1 concluído'), findsOneWidget);
    final plural = find.byKey(const ValueKey('workspace-group-Plural'));
    await tester.tap(
      find.descendant(of: plural, matching: find.byType(Checkbox)),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        '4 vídeos · 2 selecionados · 2 aguardando autorização · 2 concluídos',
      ),
      findsOneWidget,
    );
    expect(find.text('3 selecionados'), findsOneWidget);
  });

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

  testWidgets('limpar zera a seleção e restaura os campos de link e pesquisa', (
    tester,
  ) async {
    final work = _Workspace()..registeredJobs.add(1);
    await work.append(
      const CatalogResult([
        (
          position: 1,
          video: VideoMetadata(id: 'aBcDeFg1234', title: 'Rascunho'),
        ),
      ]),
    );
    await _open(tester, _Service(), workspace: work, tasks: [_task(1)]);
    await tester.tap(find.text('Marcar todos'));
    await tester.pumpAndSettle();
    final link = find.widgetWithText(TextField, 'Link do YouTube');
    final search = find.widgetWithText(
      TextField,
      'Pesquisar por título ou canal',
    );
    await tester.enterText(link, 'https://youtu.be/aBcDeFg1234');
    await tester.enterText(search, 'Tarefa');
    await tester.tap(find.text('Limpar lista'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Limpar lista'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(link).controller?.text, isEmpty);
    expect(tester.widget<TextField>(search).controller?.text, isEmpty);
    expect(find.text('A lista de trabalho está vazia.'), findsOneWidget);
    expect(
      find.textContaining('2 removidos da lista · 0 protegidos'),
      findsOneWidget,
    );
    expect(find.text('Iniciar download (0)'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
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
      await tester.tap(find.text('Marcar todos'));
      await tester.pumpAndSettle();
      expect(find.text('2 selecionados'), findsOneWidget);
      final field = find.widgetWithText(
        TextField,
        'Pesquisar por título ou canal',
      );
      await tester.enterText(field, 'canal dois');
      await tester.pumpAndSettle();
      expect(find.textContaining('Vídeo Alfa'), findsNothing);
      expect(find.textContaining('Vídeo Beta'), findsOneWidget);
      expect(find.text('2 selecionados'), findsOneWidget);
      await tester.enterText(field, 'privado');
      await tester.pumpAndSettle();
      final item = tester.widget<CheckboxListTile>(
        find.byType(CheckboxListTile),
      );
      expect(item.onChanged, isNull);
    },
  );
  testWidgets(
    'seleciona tarefas registradas elegíveis e ignora as protegidas',
    (tester) async {
      await _open(
        tester,
        _Service(),
        tasks: [
          _task(1),
          _task(2),
          _task(3, reconcile: true),
          _task(4, stage: ExecutionStage.done),
          _task(5, stage: ExecutionStage.blocked),
          _task(6, stage: ExecutionStage.downloading),
        ],
      );
      await tester.tap(find.text('Marcar todos'));
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download (2)'), findsOneWidget);
      await tester.tap(find.text('Vídeos individuais'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckboxListTile>(_checkbox('Tarefa 1')).value,
        isTrue,
      );
      expect(
        tester.widget<CheckboxListTile>(_checkbox('Tarefa 2')).value,
        isTrue,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Pesquisar por título ou canal'),
        'Tarefa 3',
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckboxListTile>(_checkbox('Tarefa 3')).onChanged,
        isNull,
      );
      await tester.tap(find.text('Selecionar somente novos'));
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download (0)'), findsOneWidget);
      await tester.tap(find.text('Inverter seleção'));
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download (2)'), findsOneWidget);
      await tester.tap(find.text('Desmarcar todos'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<FilledButton>(find.byKey(_startKey)).onPressed,
        isNull,
      );
    },
  );

  testWidgets(
    'lista mista mantém seleção filtrada e inicia só a tarefa marcada com clique duplo',
    (tester) async {
      final work = _Workspace();
      await work.append(
        const CatalogResult([
          (
            position: 1,
            video: VideoMetadata(id: 'aBcDeFg1234', title: 'Rascunho'),
          ),
        ]),
      );
      final execution = _Execution();
      await _open(
        tester,
        _Service(),
        workspace: work,
        tasks: [_task(1), _task(2)],
        execution: execution,
      );
      await tester.tap(find.text('Marcar todos'));
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download (3)'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Pesquisar por título ou canal'),
        'Tarefa 2',
      );
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download (3)'), findsOneWidget);
      expect(find.text('Rascunho'), findsNothing);
      await tester.tap(_checkbox('Tarefa 2'));
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download (2)'), findsOneWidget);
      await tester.tap(find.text('Inverter seleção'));
      await tester.pumpAndSettle();
      expect(find.text('Iniciar download (1)'), findsOneWidget);
      expect(work.rows.single.selected, isFalse);
      expect(
        tester.widget<CheckboxListTile>(_checkbox('Tarefa 2')).value,
        isTrue,
      );
      await tester.tap(find.byKey(_startKey));
      await tester.tap(find.byKey(_startKey));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(execution.batches, [
        [2],
      ]);
    },
  );

  testWidgets('destino indefinido de rascunho não bloqueia tarefa elegível', (
    tester,
  ) async {
    final work = _Workspace();
    await work.append(
      const CatalogResult([
        (
          position: 1,
          video: VideoMetadata(id: 'aBcDeFg1234', title: 'Sem destino'),
        ),
      ]),
    );
    final execution = _Execution();
    await _open(
      tester,
      _Service(),
      workspace: work,
      tasks: [_task(1)],
      execution: execution,
      destinationConfigured: false,
    );
    await tester.tap(find.text('Marcar todos'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_startKey));
    await tester.pumpAndSettle();
    expect(execution.batches, [
      [1],
    ]);
    expect(find.textContaining('1 com destino inválido'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('somente novos exclui publicados, pendentes e indisponíveis', (
    tester,
  ) async {
    final work = _Workspace();
    await work.append(
      const CatalogResult(
        [
          (position: 1, video: VideoMetadata(id: 'aBcDeFg1234', title: 'Novo')),
          (
            position: 2,
            video: VideoMetadata(id: 'aBcDeFg1235', title: 'Publicado'),
          ),
          (
            position: 3,
            video: VideoMetadata(id: 'aBcDeFg1236', title: 'Duplicado'),
          ),
          (
            position: 4,
            video: VideoMetadata(
              id: 'aBcDeFg1237',
              title: 'Indisponível',
              availability: Availability.unavailable,
            ),
          ),
        ],
        playlistId: 'PL-fixture',
        title: 'Playlist de teste',
      ),
    );
    final destination = WindowsPath.parse(r'C:\Validação');
    final profile = OutputOptions().identity;
    final repository = _Repository(
      history: [
        (
          videoId: 'aBcDeFg1235',
          outputIdentity: profile,
          destination: destination,
          destinationKey: destination.identity,
          bytes: 123,
          height: 480,
          bitrate: null,
          artifact: WindowsPath.parse(r'C:\Validação\Publicado.mp4'),
          format: 'mp4',
          physicalKey: null,
          sha256: null,
          ambiguous: false,
          expectation: const MediaExpectation(format: 'mp4'),
        ),
      ],
      active: [
        (
          videoId: 'aBcDeFg1236',
          outputIdentity: profile,
          destinationKey: destination.identity,
          destination: destination,
          fileKey: null,
          physicalFileKey: null,
          format: 'mp4',
        ),
      ],
    );
    await _open(
      tester,
      _Service(),
      workspace: work,
      tasks: [_task(12)],
      repository: repository,
    );
    await tester.tap(find.text('Marcar todos'));
    await tester.pumpAndSettle();
    expect(find.text('Iniciar download (4)'), findsOneWidget);
    await tester.tap(find.text('Selecionar somente novos'));
    await tester.pumpAndSettle();
    expect(find.text('Iniciar download (1)'), findsOneWidget);
    expect(
      work.rows.where((row) => row.selected).map((row) => row.video.title),
      ['Novo'],
    );
  });

  testWidgets(
    'mantém as ações fixas e os controles alinhados nas três resoluções',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await _open(tester, _Service(), tasks: [_task(1)]);
      for (final size in [
        const Size(1024, 768),
        const Size(1280, 720),
        const Size(1920, 1080),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final start = tester.getRect(find.byKey(_startKey));
        final clear = tester.getRect(find.text('Limpar lista'));
        final output = tester.getCenter(find.byTooltip('Opções globais'));
        final destination = tester.getCenter(
          find.byTooltip(r'Destino: C:\Validação'),
        );
        expect(output.dy, destination.dy);
        expect(start.center.dy, closeTo(clear.center.dy, 1));
        expect(start.bottom, greaterThan(size.height - 30));
        expect(tester.takeException(), isNull);
      }
    },
  );
}
