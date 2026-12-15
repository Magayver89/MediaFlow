import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/database_startup.dart';
import 'package:mediaflow/core/desktop_platform.dart';
import 'package:mediaflow/core/desktop_preferences.dart';
import 'package:mediaflow/core/mediaflow_app.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/catalog/metadata.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/domain/catalog/workspace.dart';
import 'package:mediaflow/domain/execution/authorized_queue.dart';
import 'package:mediaflow/domain/execution/conversion_preferences.dart';
import 'package:mediaflow/domain/execution/execution.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';
import 'package:mediaflow/domain/settings/desktop_preference.dart';
import 'package:mediaflow/features/catalog/catalog_panel.dart';
import 'package:mediaflow/features/catalog/catalog_providers.dart';
import 'package:mediaflow/features/downloads/execution_controller.dart';
import 'package:mediaflow/features/downloads/downloads_page.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/services/execution/batch_scheduler.dart';
import 'package:path/path.dart' as p;

const _url = 'https://youtu.be/aBcDeFg1234';
const _marker = 'MARCADOR_SINTETICO_NAO_EXIBIR';

void registerP07VisualTests() {
  testWidgets(
    'P07 valida clipboard injetado, teclado e matriz visual sintética',
    (tester) async {
      final binding = tester.binding;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final quick = Platform.environment['MEDIAFLOW_P07_VISUAL_SMOKE'] == '1';
      final sizes = quick
          ? const [Size(1280, 720)]
          : const [Size(1024, 768), Size(1280, 720), Size(1920, 1080)];
      final themes = quick
          ? const [AppearancePreference.dark]
          : AppearancePreference.values;
      final output = Platform.environment['MEDIAFLOW_P07_SCREENSHOTS'];

      for (final theme in themes) {
        for (final size in sizes) {
          tester.view.physicalSize = size;
          await binding.setSurfaceSize(size);
          final root = await Directory.systemTemp.createTemp(
            'mediaflow-p07-visual-',
          );
          final settings = SqliteInfrastructureSettings(
            p.join(root.path, 'visual.db'),
          );
          final appearance = FileAppearanceRepository(root);
          await tester.runAsync(() async {
            await settings.initialize();
            await appearance.save(theme);
          });
          final platform = _SyntheticDesktop();
          final key = GlobalKey();
          late _VisualExecution run;
          var pending = <AuthorizedBatch>[];
          late ProviderContainer container;
          Future<void> mount({required bool operational}) async {
            run = _VisualExecution();
            await tester.pumpWidget(
              RepaintBoundary(
                key: key,
                child: ProviderScope(
                  key: ValueKey(operational),
                  overrides: [
                    infrastructureSettingsProvider.overrideWithValue(settings),
                    appearanceRepositoryProvider.overrideWithValue(appearance),
                    desktopSessionEnabledProvider.overrideWithValue(
                      operational,
                    ),
                    desktopPlatformProvider.overrideWithValue(platform),
                    workspaceProvider.overrideWith((ref) async => _workspace),
                    defaultCatalogDestinationProvider.overrideWith(
                      (ref) async => null,
                    ),
                    pendingBatchesProvider.overrideWith((ref) async => pending),
                    queueGroupsProvider.overrideWith(
                      (ref) async => const <QueueGroup>[],
                    ),
                    queueOverviewProvider.overrideWith((ref, id) async => null),
                    executionTasksProvider.overrideWith((ref) async {
                      return ref.watch(executionControllerProvider).active
                          ? _tasks
                          : [];
                    }),
                    executionControllerProvider.overrideWith(() => run),
                    librarySynchronizationProvider.overrideWith(
                      (ref) async =>
                          (verified: 0, available: 0, removed: 0, busy: false),
                    ),
                    libraryEntriesProvider.overrideWith((ref) async => []),
                  ],
                  child: const MediaFlowApp(),
                ),
              ),
            );
            await tester.pumpAndSettle();
            container = ProviderScope.containerOf(
              tester.element(find.byType(MediaFlowApp)),
            );
            await tester.runAsync(
              () => container.read(databaseStartupProvider.future),
            );
            await tester.pumpAndSettle();
          }

          Future<void> capture(String state) async {
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.textContaining(_marker), findsNothing);
            if (output == null) return;
            final boundary =
                key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = await boundary.toImage();
            try {
              expect(image.width, size.width.toInt());
              expect(image.height, size.height.toInt());
              final bytes = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              final name =
                  '${image.width}x${image.height}-p07-${theme.name}-$state.png';
              await File(p.join(output, name)).writeAsBytes(
                bytes.buffer.asUint8List(
                  bytes.offsetInBytes,
                  bytes.lengthInBytes,
                ),
              );
            } finally {
              image.dispose();
            }
          }

          Future<void> shortcut(LogicalKeyboardKey key) async {
            await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
            await tester.sendKeyEvent(key);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
            await tester.pumpAndSettle();
          }

          Finder field(String label) => find.widgetWithText(TextField, label);

          try {
            await mount(operational: false);
            expect(platform.observer, isNull);
            platform.emit(DesktopEvent.clipboard, _url);
            expect(find.text('Link do YouTube detectado'), findsNothing);
            await mount(operational: true);
            await tester.runAsync(() async {
              for (var tries = 0; tries < 60; tries++) {
                if (container.read(clipboardOwnerProvider) &&
                    container.read(desktopPreferencesProvider).hasValue) {
                  return;
                }
                await Future<void>.delayed(const Duration(milliseconds: 25));
              }
            });
            expect(container.read(clipboardOwnerProvider), isTrue);
            expect(platform.clipboard, isFalse);
            platform.emit(DesktopEvent.clipboard, _url);
            await tester.pumpAndSettle();
            expect(find.text('Link do YouTube detectado'), findsNothing);
            await capture('inicio-monitor-desligado');
            await shortcut(LogicalKeyboardKey.keyL);
            final linkField = field('Link do YouTube');
            expect(
              tester.widget<TextField>(linkField).focusNode!.hasFocus,
              isTrue,
            );
            await capture('atalho-link');
            await shortcut(LogicalKeyboardKey.keyF);
            expect(
              tester
                  .widget<TextField>(field('Pesquisar por título ou canal'))
                  .focusNode!
                  .hasFocus,
              isTrue,
              reason: 'Ctrl+F deve focar a pesquisa em Início',
            );

            Future<void> monitor(bool enabled) => tester.runAsync(() async {
              await container
                  .read(desktopPreferencesProvider.notifier)
                  .save(DesktopPreference.clipboard, enabled);
            });
            await monitor(true);
            expect(platform.clipboard, isTrue);
            platform.emit(
              DesktopEvent.clipboard,
              '$_marker\n$_url?si=$_marker',
            );
            await tester.pumpAndSettle();
            expect(find.text('Link do YouTube detectado'), findsOneWidget);
            await capture('link-detectado');
            await tester.tap(find.text('Ignorar'));
            await tester.pumpAndSettle();
            expect(find.text('Link do YouTube detectado'), findsNothing);
            await capture('link-ignorado');

            await tester.enterText(linkField, 'https://youtu.be/aBcDeFg1235');
            platform.emit(
              DesktopEvent.clipboard,
              '$_url?list=PL123\nhttps://youtu.be/aBcDeFg1236',
            );
            await tester.pumpAndSettle();
            await capture('rascunho-preservado');
            await tester.tap(find.text('Usar link'));
            await tester.pumpAndSettle();
            final batchField = field('Links do YouTube');
            final initial = tester
                .widget<TextField>(batchField)
                .controller!
                .text;
            expect(initial, contains('aBcDeFg1235'));
            expect(initial, contains('list=PL123'));
            await tester.enterText(
              batchField,
              '$initial\n$_url?list=PL123\ninválido',
            );
            await tester.tap(find.text('Revisar links'));
            await tester.pumpAndSettle();
            expect(
              find.text('3 válidos · 1 inválido · 1 duplicado'),
              findsOneWidget,
            );
            await capture('varios-links');
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            expect(
              tester.widget<TextField>(linkField).controller!.text,
              'https://youtu.be/aBcDeFg1235',
            );
            expect(
              find.textContaining('1h 35min de duração conhecida'),
              findsOneWidget,
            );
            await capture('duracao-parcial');

            run.active();
            await capture('fila-ativa');
            platform.emit(DesktopEvent.close);
            await tester.pumpAndSettle();
            expect(find.text('Parar com segurança e sair'), findsOneWidget);
            await capture('confirmar-saida');
            await tester.tap(find.text('Cancelar saída'));
            await tester.pumpAndSettle();
            platform.emit(DesktopEvent.pause);
            await tester.pumpAndSettle();
            expect(find.text('Pausando…'), findsOneWidget);
            run.idle();
            pending = [_batch(null)];
            container.invalidate(pendingBatchesProvider);
            await capture('fila-pausada');
            pending = [_batch(ExecutionIssue.uncertain)];
            container.invalidate(pendingBatchesProvider);
            await capture('fila-bloqueada');
            expect(platform.lastMenu?['resume'], isFalse);
            platform.emit(DesktopEvent.resume);
            await tester.pumpAndSettle();
            expect(run.starts, 0);

            Future<void> representative(
              String title,
              List<String> lines,
              String name,
            ) async {
              unawaited(
                showDialog<void>(
                  context: tester.element(find.byType(CatalogPanel)),
                  builder: (_) => AlertDialog(
                    title: Text(title),
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: lines.map(Text.new).toList(),
                    ),
                  ),
                ),
              );
              await capture(name);
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
            }

            await representative('Menu da bandeja', [
              'Fila bloqueada · 1 pendente',
              'Abrir MediaFlow',
              'Pausar fila',
              'Continuar fila',
              'Parar fila',
              'Sair do MediaFlow',
            ], 'bandeja-fixture');
            await representative('MediaFlow', [
              'Fila bloqueada. Abra o MediaFlow para verificar.',
            ], 'notificacao-fixture');

            await tester.runAsync(() async {
              await container
                  .read(desktopPreferencesProvider.notifier)
                  .save(DesktopPreference.notifications, true);
            });
            platform.emit(DesktopEvent.openDownloads);
            await tester.pumpAndSettle();
            expect(find.text('Biblioteca de downloads'), findsOneWidget);
            expect(run.starts, 0);
            await shortcut(LogicalKeyboardKey.keyF);
            expect(
              tester
                  .widget<TextField>(field('Pesquisar na biblioteca'))
                  .focusNode!
                  .hasFocus,
              isTrue,
              reason: 'Ctrl+F deve focar a pesquisa em Downloads',
            );
            await capture('downloads');
            await tester.tap(find.byIcon(Icons.settings_outlined));
            await tester.pumpAndSettle();
            await tester.ensureVisible(
              find.text('Comportamento do aplicativo'),
            );
            await capture('preferencias-monitor-ligado');
            await monitor(false);
            expect(platform.clipboard, isFalse);
            await capture('preferencias-monitor-desligado');
            expect(
              platform.commands.where((entry) => entry == 'notify'),
              isEmpty,
            );
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
            await tester.runAsync(() async {
              await Future<void>.delayed(const Duration(milliseconds: 120));
              await root.delete(recursive: true);
            });
          }
        }
      }
      await binding.setSurfaceSize(null);
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

class _SyntheticDesktop implements DesktopPlatform {
  void Function(DesktopEvent, String?)? observer;
  final commands = <String>[];
  Map<Object?, Object?>? lastMenu;
  bool clipboard = false;

  void emit(DesktopEvent event, [String? text]) => observer?.call(event, text);

  @override
  void listen(void Function(DesktopEvent, String?)? observer) =>
      this.observer = observer;

  @override
  Future<bool> send(String method, [Object? arguments]) async {
    commands.add(method);
    if (method == 'configure') {
      clipboard = (arguments as Map)['clipboard'] == true;
    } else if (method == 'menu') {
      lastMenu = arguments as Map<Object?, Object?>;
    }
    return true;
  }
}

class _VisualExecution extends ExecutionController {
  var starts = 0;

  void active() => state = (
    active: true,
    progress: null,
    progressByJob: const {},
    transition: null,
    batchId: 1,
    message: null,
    authorized: const {1},
  );

  void idle() => state = (
    active: false,
    progress: null,
    progressByJob: const {},
    transition: null,
    batchId: 1,
    message: null,
    authorized: const {},
  );

  @override
  Future<void> start(
    List<int> selected, {
    required bool keepOriginal,
    int? retryAttempt,
    int? batchId,
  }) async {
    starts++;
  }

  @override
  void pause() {
    state = (
      active: true,
      progress: null,
      progressByJob: const {},
      transition: BatchCommand.pause,
      batchId: 1,
      message: null,
      authorized: const {1},
    );
  }
}

AuthorizedBatch _batch(ExecutionIssue? issue) => (
  id: 1,
  pending: [1],
  keepOriginal: false,
  conversion: const ConversionPreferences(),
  issue: issue,
);

final _workspace = WorkspaceSnapshot(
  (destination: '', output: OutputOptions(), keepOriginal: false),
  [
    for (var id = 1; id <= 2; id++)
      (
        id: id,
        position: id,
        video: VideoMetadata(
          id: 'aBcDeFg123$id',
          title: 'Vídeo de exemplo $id',
          durationMs: id == 1 ? 5700000 : null,
          availability: Availability.available,
        ),
        playlistId: 'PL123',
        playlistTitle: 'Playlist de exemplo',
        jobId: null,
        selected: true,
        output: null,
        destination: null,
        decision: null,
        reuse: false,
      ),
  ],
  const {},
  const {},
);

const _tasks = <ExecutionTask>[
  (
    id: 1,
    title: 'Tarefa sintética',
    playlistId: null,
    playlistTitle: null,
    position: null,
    channel: null,
    durationMs: null,
    profile: 'mp4',
    plannedPath: null,
    publishedPath: null,
    stagingPath: null,
    height: 720,
    bitrate: null,
    stage: ExecutionStage.downloading,
    issue: null,
    detail: null,
    warnings: [],
    runnable: true,
    subtitlesPending: false,
    retryAttempt: null,
    encoder: null,
    device: null,
    requiresReconciliation: false,
  ),
];
