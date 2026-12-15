import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/mediaflow_app.dart';
import 'package:mediaflow/domain/catalog/workspace.dart';
import 'package:mediaflow/domain/catalog/planning.dart';
import 'package:mediaflow/features/catalog/catalog_providers.dart';
import 'package:mediaflow/features/downloads/downloads_page.dart';
import 'package:mediaflow/core/database_startup.dart';
import 'package:mediaflow/core/desktop_preferences.dart';
import 'package:mediaflow/core/technical_services.dart';
import 'package:mediaflow/data/sqlite/media_database.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';
import 'package:mediaflow/domain/settings/appearance_repository.dart';
import 'package:mediaflow/domain/settings/desktop_preference.dart';
import 'package:mediaflow/features/downloads/execution_controller.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/features/settings/diagnostics_panel.dart';
import 'package:mediaflow/features/settings/settings_page.dart';
import 'package:path/path.dart' as p;

class _MemoryAppearanceRepository implements AppearanceRepository {
  var preference = AppearancePreference.system;
  var failRead = false;
  var failSave = false;

  @override
  Future<AppearancePreference> read() async {
    if (failRead) throw StateError('Falha de leitura simulada');
    return preference;
  }

  @override
  Future<void> save(AppearancePreference preference) async {
    if (failSave) throw StateError('Falha de gravação simulada');
    this.preference = preference;
  }
}

class _InitialDesktopPreferences extends DesktopPreferences {
  @override
  Future<Set<DesktopPreference>> build() async => {};
}

Future<void> _openApp(
  WidgetTester tester,
  _MemoryAppearanceRepository repository, {
  Size size = const Size(1100, 680),
  double textScale = 1,
  Future<DatabaseStatus>? startup,
  bool firstRun = false,
  bool operational = false,
  GlobalKey? captureKey,
}) async {
  final dispatcher = tester.binding.platformDispatcher;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  dispatcher.textScaleFactorTestValue = textScale;

  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(dispatcher.clearTextScaleFactorTestValue);
  addTearDown(dispatcher.clearPlatformBrightnessTestValue);

  final fixture = operational
      ? Directory.systemTemp.createTempSync('mediaflow-p08-widget-')
      : null;
  if (fixture != null) {
    addTearDown(() => fixture.delete(recursive: true));
  }

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        youtubeAccessProvider.overrideWithValue(null),
        if (fixture != null)
          infrastructureSettingsProvider.overrideWithValue(
            SqliteInfrastructureSettings(
              p.join(fixture.path, 'data', 'mediaflow.db'),
            ),
          ),
        desktopSessionEnabledProvider.overrideWithValue(operational),
        desktopPreferencesProvider.overrideWith(_InitialDesktopPreferences.new),
        appearanceRepositoryProvider.overrideWithValue(repository),
        executionTasksProvider.overrideWith((ref) async => []),
        pendingBatchesProvider.overrideWith((ref) async => []),
        queueGroupsProvider.overrideWith((ref) async => []),
        queueOverviewProvider.overrideWith((ref, id) async => null),
        librarySynchronizationProvider.overrideWith(
          (ref) async => (verified: 0, available: 0, removed: 0, busy: false),
        ),
        libraryEntriesProvider.overrideWith((ref) async => []),
        defaultCatalogDestinationProvider.overrideWith((ref) async => null),
        workspaceProvider.overrideWith(
          (ref) async => WorkspaceSnapshot(
            (destination: '', output: OutputOptions(), keepOriginal: false),
            [],
            {},
            {},
          ),
        ),
        databaseStartupProvider.overrideWith(
          (ref) =>
              startup ??
              Future.value((
                path: '',
                sqliteVersion: null,
                schemaVersion: null,
                problem: null,
              )),
        ),
        infrastructureDiagnosticsProvider.overrideWith(
          (ref) => throw StateError('O diagnóstico exige ação do usuário.'),
        ),
      ],
      child: RepaintBoundary(
        key: captureKey,
        child: MediaFlowApp(firstRun: firstRun),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Brightness _brightness(WidgetTester tester) {
  return Theme.of(tester.element(find.byType(SettingsPage))).brightness;
}

void main() {
  var captureFontsLoaded = false;
  for (final size in const [
    Size(1024, 768),
    Size(1280, 720),
    Size(1920, 1080),
  ]) {
    for (final preference in AppearancePreference.values) {
      final scenario =
          '${size.width.toInt()}x${size.height.toInt()}-${preference.name}';
      testWidgets('configuração inicial preserva o layout $scenario', (
        tester,
      ) async {
        final directory = Platform.environment['MEDIAFLOW_P08_SCREENSHOTS'];
        if (directory != null && !captureFontsLoaded) {
          await tester.runAsync(() async {
            final fonts = Directory('${Platform.environment['WINDIR']}/Fonts');
            final segoe = FontLoader('Segoe UI');
            for (final name in ['segoeui.ttf', 'segoeuib.ttf']) {
              segoe.addFont(
                File.fromUri(
                  fonts.uri.resolve(name),
                ).readAsBytes().then(ByteData.sublistView),
              );
            }
            await segoe.load();
            await (FontLoader('MaterialIcons')
                  ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
                .load();
          });
          captureFontsLoaded = true;
        }
        final capture = GlobalKey();
        await _openApp(
          tester,
          _MemoryAppearanceRepository()..preference = preference,
          firstRun: true,
          operational: true,
          size: size,
          captureKey: capture,
        );
        expect(find.text('Configuração inicial'), findsOneWidget);
        expect(
          find.text('Concluir configuração').hitTestable(),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        if (directory != null) {
          await tester.runAsync(() async {
            final boundary =
                capture.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final snapshot = await boundary.toImage();
            try {
              final png = await snapshot.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await File.fromUri(
                Directory(directory).uri.resolve('$scenario.png'),
              ).writeAsBytes(
                png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
              );
            } finally {
              snapshot.dispose();
            }
          });
        }
      });
    }
  }

  testWidgets('a configuração inicial aguarda o banco e pode ser adiada', (
    tester,
  ) async {
    final database = Completer<DatabaseStatus>();
    await _openApp(
      tester,
      _MemoryAppearanceRepository(),
      firstRun: true,
      operational: true,
      startup: database.future,
      size: const Size(1024, 768),
    );
    expect(find.text('Configuração inicial'), findsNothing);
    database.complete((
      path: r'C:\Fixture\mediaflow.db',
      sqliteVersion: '3',
      schemaVersion: 15,
      problem: null,
    ));
    await tester.pumpAndSettle();
    expect(find.text('Configuração inicial'), findsOneWidget);
    expect(find.text('Instalar motores'), findsOneWidget);
    expect(find.text('Escolher pasta de destino'), findsOneWidget);
    await tester.ensureVisible(find.text('Configurar depois'));
    await tester.tap(find.text('Configurar depois'));
    await tester.pumpAndSettle();
    expect(find.text('Configuração inicial'), findsNothing);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.text('Sua mídia, do seu jeito.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('abertura provisória não apresenta configuração inicial', (
    tester,
  ) async {
    await _openApp(tester, _MemoryAppearanceRepository(), firstRun: true);
    expect(find.text('Configuração inicial'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('abre a interface enquanto o banco inicializa e informa falha', (
    tester,
  ) async {
    final startup = Completer<DatabaseStatus>();
    await _openApp(
      tester,
      _MemoryAppearanceRepository()..preference = AppearancePreference.dark,
      startup: startup.future,
    );
    expect(find.text('Sua mídia, do seu jeito.'), findsOneWidget);
    expect(
      Theme.of(tester.element(find.byType(Scaffold))).brightness,
      Brightness.dark,
    );
    expect(startup.isCompleted, isFalse);
    expect(find.byType(SnackBar), findsNothing);

    startup.complete((
      path: r'C:\Data\mediaflow.db',
      sqliteVersion: null,
      schemaVersion: null,
      problem: DatabaseProblem.corrupt,
    ));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(
      find.textContaining('Não foi possível inicializar o SQLite'),
      findsOneWidget,
    );
    expect(find.text('Sua mídia, do seu jeito.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('exibe Material 3 em pt-BR e abre todas as seções', (
    tester,
  ) async {
    await _openApp(tester, _MemoryAppearanceRepository());
    final context = tester.element(find.byType(Scaffold));
    expect(Localizations.localeOf(context), const Locale('pt', 'BR'));
    expect(Theme.of(context).useMaterial3, isTrue);
    expect(find.text('Sua mídia, do seu jeito.'), findsOneWidget);
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
      isFalse,
    );
    await tester.tap(find.byTooltip('Expandir navegação'));
    await tester.pumpAndSettle();

    const destinations = {
      'Downloads': 'Biblioteca de downloads',
      'Configurações': 'Aparência',
      'Início': 'Área de trabalho',
    };

    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).destinations,
      hasLength(3),
    );
    for (final entry in destinations.entries) {
      final label = find.descendant(
        of: find.byType(NavigationRail),
        matching: find.text(entry.key),
      );
      await tester.tap(label);
      await tester.pumpAndSettle();
      expect(find.text(entry.value), findsOneWidget);
    }
  });

  testWidgets('permite navegar pelo teclado', (tester) async {
    await _openApp(tester, _MemoryAppearanceRepository());
    for (var step = 0; step < 6; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      if (find.text('Biblioteca de downloads').evaluate().isNotEmpty) break;
    }
    expect(find.text('Biblioteca de downloads'), findsOneWidget);
  });

  testWidgets('muda de layout mantendo a seção ao redimensionar', (
    tester,
  ) async {
    await _openApp(
      tester,
      _MemoryAppearanceRepository(),
      size: const Size(1920, 1080),
    );
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(760, 500);
    await tester.pumpAndSettle();
    expect(
      tester.widget<NavigationRail>(find.byType(NavigationRail)).extended,
      isFalse,
    );
    expect(find.text('Aparência'), findsOneWidget);

    tester.view.physicalSize = const Size(360, 400);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('Aparência'), findsOneWidget);
    final context = tester.element(find.byType(Scaffold));
    await tester.tap(
      find.byTooltip(MaterialLocalizations.of(context).openAppDrawerTooltip),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(Drawer),
        matching: find.text('Downloads'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Biblioteca de downloads'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mantém a interface utilizável com texto ampliado', (
    tester,
  ) async {
    await _openApp(
      tester,
      _MemoryAppearanceRepository(),
      size: const Size(360, 400),
      textScale: 2,
    );
    await tester.tap(find.byType(DrawerButton));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Configurações'),
      80,
      scrollable: find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configurações').hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Segue o tema do Windows'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('aplica os temas manual e automático e salva as escolhas', (
    tester,
  ) async {
    final repository = _MemoryAppearanceRepository();
    await _openApp(tester, repository);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();

    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(_brightness(tester), Brightness.dark);

    await tester.tap(find.text('Claro'));
    await tester.pumpAndSettle();
    expect(_brightness(tester), Brightness.light);
    expect(repository.preference, AppearancePreference.light);

    dispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.tap(find.text('Escuro'));
    await tester.pumpAndSettle();
    expect(_brightness(tester), Brightness.dark);
    expect(repository.preference, AppearancePreference.dark);

    await tester.tap(find.text('Sistema'));
    await tester.pumpAndSettle();
    expect(_brightness(tester), Brightness.light);
    expect(repository.preference, AppearancePreference.system);
  });

  testWidgets('mantém a escolha atual se a gravação falhar', (tester) async {
    final repository = _MemoryAppearanceRepository()
      ..preference = AppearancePreference.light
      ..failSave = true;
    await _openApp(tester, repository);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Escuro'));
    await tester.pumpAndSettle();
    expect(find.text('Não foi possível salvar o tema.'), findsOneWidget);
    expect(repository.preference, AppearancePreference.light);
    expect(_brightness(tester), Brightness.light);
  });

  testWidgets('permite tentar novamente após uma falha de leitura', (
    tester,
  ) async {
    final repository = _MemoryAppearanceRepository()..failRead = true;
    await _openApp(tester, repository);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Não foi possível carregar o tema.'), findsOneWidget);

    repository.failRead = false;
    await tester.tap(find.text('Tentar novamente'));
    await tester.pumpAndSettle();
    expect(find.text('Sistema'), findsOneWidget);
  });
}
