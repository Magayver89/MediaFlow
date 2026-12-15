import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mediaflow/core/database_startup.dart';
import 'package:mediaflow/core/mediaflow_app.dart';
import 'package:mediaflow/core/technical_services.dart';
import 'package:mediaflow/core/windows_path.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_access_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_technical_log.dart';
import 'package:mediaflow/domain/infrastructure/access_configuration.dart';
import 'package:mediaflow/domain/infrastructure/infrastructure_settings.dart';
import 'package:mediaflow/domain/infrastructure/technical_log.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';
import 'package:mediaflow/features/catalog/catalog_providers.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/features/settings/diagnostics_panel.dart';
import 'package:mediaflow/features/settings/updates_panel.dart';
import 'package:mediaflow/services/catalog/youtube_metadata_service.dart';
import 'package:mediaflow/services/engines/engine_manager.dart';
import 'package:mediaflow/services/infrastructure/infrastructure_diagnostics.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/infrastructure/windows_reference_vault.dart';
import 'package:mediaflow/services/infrastructure/youtube_access.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

final class _FixtureReleases implements ReleaseSource {
  bool showAppRelease = false;
  Completer<void>? denoDownload;

  @override
  Future<OfficialRelease?> latest(
    UpdateComponent component,
    ProcessCancellation signal,
  ) async {
    if (showAppRelease && component == UpdateComponent.mediaFlow) {
      return (
        component: component,
        version: '0.1.1',
        tag: 'v0.1.1',
        publishedAt: DateTime.utc(2026, 12, 15),
        asset: 'MediaFlow-Windows-x64.zip',
        sha256: 'a' * 64,
        size: 1024,
      );
    }
    if (denoDownload != null && component == UpdateComponent.deno) {
      return (
        component: component,
        version: '2.99.0',
        tag: 'v2.99.0',
        publishedAt: DateTime.utc(2026, 12, 15),
        asset: 'deno-x86_64-pc-windows-msvc.zip',
        sha256: 'a' * 64,
        size: 3,
      );
    }
    return null;
  }

  @override
  Future<void> download(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress,
  ) async {
    final gate = denoDownload;
    if (release.component != UpdateComponent.deno || gate == null) {
      throw StateError('Download indevido em fixture visual');
    }
    await output.create(exclusive: true);
    await output.writeAsBytes([1], flush: true);
    progress(1, 3);
    await gate.future;
    await output.writeAsBytes([2, 3], mode: FileMode.append, flush: true);
  }

  @override
  Future<List<int>> ytDlpSignatureFile(
    OfficialRelease release,
    String name,
    ProcessCancellation signal,
  ) => throw StateError('Consulta de assinatura indevida em fixture visual');
}

void registerP06NativeTests() {
  testWidgets(
    'Configurações P06 preserva o layout nas três resoluções e temas',
    (tester) async {
      final root = await Directory.systemTemp.createTemp(
        'mediaflow-p06-capture-',
      );
      addTearDown(() => root.delete(recursive: true));
      final database = p.join(root.path, 'isolated.db');
      final settings = SqliteInfrastructureSettings(database);
      final appearance = FileAppearanceRepository(root);
      await tester.runAsync(
        () => SqliteTechnicalLog(database).append([
          (
            recordedAt: DateTime.now(),
            level: LogLevel.warn,
            component: LogComponent.access,
            operation: LogOperation.accessTest,
            outcome: LogOutcome.limited,
            durationMs: 260,
            exitCode: null,
            queueEvent: null,
          ),
        ]),
      );
      final key = GlobalKey();
      const picker = MethodChannel('mediaflow/windows_paths');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(picker, (
        message,
      ) async {
        if (message.method == 'pickAccessFile') {
          return r'C:\fixture\referencia-sintetica.txt';
        }
        if (message.method == 'buildInformation') {
          return {'version': '0.1.0+1', 'architecture': 'x64'};
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          picker,
          null,
        ),
      );
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 768);
      final releases = _FixtureReleases();

      Future<void> capture(String label) => _capture(tester, key, label);

      for (final theme in AppearancePreference.values) {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await appearance.save(theme);
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(theme),
            overrides: [
              infrastructureSettingsProvider.overrideWithValue(settings),
              appearanceRepositoryProvider.overrideWithValue(appearance),
              releaseSourceProvider.overrideWithValue(releases),
            ],
            child: RepaintBoundary(key: key, child: const MediaFlowApp()),
          ),
        );
        await tester.pumpAndSettle();
        final settingsButton = find.byTooltip('Configurações');
        if (settingsButton.evaluate().isNotEmpty) {
          await tester.tap(settingsButton.first);
        } else {
          await tester.tap(find.byIcon(Icons.settings_outlined).first);
        }
        await tester.pumpAndSettle();
        for (final resolution in const [
          Size(1024, 768),
          Size(1280, 720),
          Size(1920, 1080),
        ]) {
          tester.view.physicalSize = resolution;
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.text('Acesso ao YouTube'));
          await tester.pumpAndSettle();
          expect(find.text('Sem autenticação'), findsOneWidget);
          expect(find.text('Arquivo local autorizado'), findsOneWidget);
          expect(
            find.text('Perfil do Firefox indisponível neste dispositivo.'),
            findsOneWidget,
          );
          await capture('p06-acesso-${theme.name}');
        }
        if (theme == AppearancePreference.dark) {
          final fileOption = find.text('Arquivo local autorizado');
          await tester.ensureVisible(fileOption);
          await tester.tap(fileOption);
          await tester.pumpAndSettle();
          final choose = find.text('Selecionar arquivo local');
          await tester.ensureVisible(choose);
          await tester.tap(choose);
          await tester.pumpAndSettle();
          expect(
            find.text('Fonte selecionada para confirmação.'),
            findsOneWidget,
          );
          expect(find.textContaining('referencia-sintetica.txt'), findsNothing);
          await capture('p06-arquivo-autorizado');
          await tester.ensureVisible(find.text('Registros técnicos'));
          await tester.tap(find.text('Registros técnicos'));
          await tester.pumpAndSettle();
          expect(find.textContaining('Bloqueio do provedor'), findsOneWidget);
          await capture('p06-logs-sanitizados');
          final filter = find.widgetWithText(TextField, 'Pesquisar nos logs');
          await tester.ensureVisible(filter);
          await tester.enterText(filter, 'entrada ausente');
          tester.widget<TextField>(filter).onSubmitted!('entrada ausente');
          await tester.pumpAndSettle();
          expect(
            find.text('Nenhum registro para os filtros selecionados.'),
            findsOneWidget,
          );
          await capture('p06-logs-vazios-filtrados');
          await tester.enterText(filter, 'bloqueio do provedor');
          tester.widget<TextField>(filter).onSubmitted!('bloqueio do provedor');
          await tester.pumpAndSettle();
          final filteredEntry = find.textContaining('Bloqueio do provedor');
          for (
            var attempt = 0;
            filteredEntry.evaluate().isEmpty && attempt < 40;
            attempt++
          ) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(filteredEntry, findsOneWidget);
          await capture('p06-logs-filtrados');
          final appUpdate = find.text('Magayver89/MediaFlow');
          await tester.ensureVisible(appUpdate);
          await tester.tap(appUpdate);
          await tester.pumpAndSettle();
          final check = find.text('Consultar versão oficial');
          await tester.ensureVisible(check);
          await tester.tap(check);
          await tester.pumpAndSettle();
          expect(
            find.text('Nenhuma atualização oficial disponível.'),
            findsOneWidget,
          );
          await capture('p06-sem-release-oficial');
          releases.showAppRelease = true;
          await tester.tap(check);
          await tester.pumpAndSettle();
          expect(find.text('Verificar e ativar'), findsOneWidget);
          await capture('p06-atualizacao-disponivel-fixture');
          releases.showAppRelease = false;
        }
      }
    },
  );
  testWidgets('P06-R2 cobre acesso Firefox e diagnóstico em perfil sintético', (
    tester,
  ) async {
    final root = await Directory.systemTemp.createTemp('mediaflow-p06-r2-ui-');
    addTearDown(() => root.delete(recursive: true));
    final profiles = Directory(p.join(root.path, 'profiles'));
    final originalPath = p.join(profiles.path, _privateMarker);
    final original = await Directory(originalPath).create(recursive: true);
    await File(p.join(original.path, 'cookies.sqlite')).create();

    final database = p.join(root.path, 'fixture.db');
    final settings = SqliteInfrastructureSettings(database);
    await settings.setPath(
      InfrastructurePath.ytDlp,
      WindowsPath.parse(r'C:\fixture\yt-dlp.exe'),
    );
    final access = YoutubeAccess(
      SqliteAccessRepository(database),
      const WindowsReferenceVault(),
      WindowsPath.parse(profiles.path),
    );
    final appearance = FileAppearanceRepository(root);
    await appearance.save(AppearancePreference.dark);
    final export = File(p.join(root.path, 'diagnostic.txt'));
    final runner = _FixtureAccessRunner();
    final releases = _FixtureReleases();
    final key = GlobalKey();
    const picker = MethodChannel('mediaflow/windows_paths');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      picker,
      (message) async => switch (message.method) {
        'pickDirectory' => originalPath,
        'saveDiagnosticText' => export.path,
        'buildInformation' => {'version': '0.1.0+1', 'architecture': 'x64'},
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        picker,
        null,
      ),
    );
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          infrastructureSettingsProvider.overrideWithValue(settings),
          appearanceRepositoryProvider.overrideWithValue(appearance),
          youtubeAccessProvider.overrideWithValue(access),
          releaseSourceProvider.overrideWithValue(releases),
          metadataServiceProvider.overrideWithValue(
            YoutubeMetadataService(
              settings,
              EngineManager(runner, const _FixtureEngineFiles()),
              runner,
            ),
          ),
          infrastructureDiagnosticsProvider.overrideWithValue(
            const _FixtureDiagnostics(),
          ),
        ],
        child: RepaintBoundary(key: key, child: const MediaFlowApp()),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> capture(String label) async {
      expect(find.textContaining(_privateMarker), findsNothing);
      expect(find.textContaining(_videoId), findsNothing);
      await _capture(tester, key, 'p06-r2-$label');
    }

    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> query() async {
      await tap('Testar acesso');
      await tester.enterText(
        find.widgetWithText(TextField, 'Link autorizado'),
        'https://www.youtube.com/watch?v=$_videoId',
      );
      await tester.tap(find.text('Autorizar consulta'));
      await tester.pump(const Duration(milliseconds: 350));
    }

    expect(find.text('Área de trabalho'), findsOneWidget);
    await capture('inicio-preservado');
    final downloads = find.byTooltip('Downloads');
    await tester.tap(
      downloads.evaluate().isNotEmpty
          ? downloads.first
          : find.byIcon(Icons.file_download_outlined).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Biblioteca de downloads'), findsOneWidget);
    await capture('downloads-preservado');

    final settingsButton = find.byTooltip('Configurações');
    await tester.tap(
      settingsButton.evaluate().isNotEmpty
          ? settingsButton.first
          : find.byIcon(Icons.settings_outlined).first,
    );
    await tester.pumpAndSettle();
    await tap('Navegador autorizado');
    await tap('Selecionar perfil Firefox');
    await tap('Salvar');
    await tap('Autorizar');
    await _eventually(tester, 'Configuração salva. Acesso ainda não testado.');
    expect(
      find.text('Referência protegida neste dispositivo.'),
      findsOneWidget,
    );
    await capture('firefox-autorizado');

    runner.hold = Completer<void>();
    await query();
    try {
      await _eventually(tester, 'Cancelar consulta');
      await capture('teste-acesso-andamento');
    } finally {
      runner.hold!.complete();
    }
    await _eventually(
      tester,
      'Consulta concluída. A validade da sessão não pôde ser comprovada.',
    );
    await capture('teste-acesso-sucesso');

    runner.fail = true;
    await query();
    await _eventually(tester, 'Não foi possível conectar ao provedor.');
    await capture('teste-acesso-falha');
    expect(runner.consultations, 2);

    await original.rename(p.join(profiles.path, 'prior-fixture'));
    final replacement = await Directory(originalPath).create();
    await File(p.join(replacement.path, 'cookies.sqlite')).create();
    await query();
    await _eventually(tester, AccessProblem.changed.label);
    expect(runner.consultations, 2);
    await capture('identidade-firefox-divergente');

    await tap('Desconectar');
    await _eventually(tester, 'Configuração salva. Acesso ainda não testado.');
    expect((await access.repository.load()).mode, AccessMode.anonymous);
    expect(await replacement.exists(), isTrue);
    await capture('desconexao');

    await tap('Executar diagnóstico');
    await _eventually(tester, 'Exportar diagnóstico sanitizado');
    await capture('diagnostico');
    await tap('Exportar diagnóstico sanitizado');
    await _eventually(tester, 'Diagnóstico sanitizado salvo.');
    await capture('exportacao-sanitizada');
    final document = await export.readAsString();
    expect(document, contains('Diagnóstico sanitizado do MediaFlow'));
    expect(document, contains('SQLite · esquema 14'));
    expect(document, contains(LogOperation.configuration.label));
    expect(document, contains(LogOutcome.sourceChanged.label));
    expect(document, isNot(contains(_privateMarker)));
    expect(document, isNot(contains(_videoId)));
    expect(document, isNot(contains(r'C:\fixture')));

    final download = releases.denoDownload = Completer<void>();
    try {
      await tap('denoland/deno');
      await tap('Consultar versão oficial');
      await _eventually(tester, 'Verificar e ativar');
      await tap('Verificar e ativar');
      await tester.tap(find.text('Autorizar'));
      final progress = find.byWidgetPredicate(
        (widget) => widget is LinearProgressIndicator && widget.value == 1 / 3,
      );
      await _waitFor(tester, progress);
      await capture('progresso-atualizacao');
    } finally {
      download.complete();
    }
    await _eventually(tester, UpdateProblem.integrity.label);
    expect(
      (await SqliteTechnicalLog(database).page()).any(
        (entry) =>
            entry.operation == LogOperation.activate &&
            entry.outcome == LogOutcome.integrity,
      ),
      isTrue,
    );
    await capture('pacote-recusado');
  });
}

const _videoId = 'R2f1xture01';
const _privateMarker = 'P06_R2_PRIVATE_VISUAL_MARKER';

Future<void> _capture(WidgetTester tester, GlobalKey key, String label) async {
  expect(tester.takeException(), isNull);
  final target = Platform.environment['MEDIAFLOW_P06_SCREENSHOTS'];
  if (target == null) return;
  final image =
      await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
          .toImage();
  try {
    expect(
      (image.width.toDouble(), image.height.toDouble()),
      (tester.view.physicalSize.width, tester.view.physicalSize.height),
    );
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    await File(
      p.join(target, '${image.width}x${image.height}-$label.png'),
    ).writeAsBytes(
      png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      flush: true,
    );
  } finally {
    image.dispose();
  }
}

Future<void> _eventually(WidgetTester tester, String text) =>
    _waitFor(tester, find.text(text));

Future<void> _waitFor(WidgetTester tester, Finder target) async {
  for (var attempt = 0; target.evaluate().isEmpty && attempt < 80; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
}

final class _FixtureAccessRunner implements ProcessRunner {
  Completer<void>? hold;
  bool fail = false;
  int consultations = 0;

  @override
  Future<ProcessReport> run(
    ProcessRequest request, {
    ProcessCancellation? cancellation,
    void Function(OutputChunk)? onOutput,
  }) async {
    expect(request.arguments, contains('--skip-download'));
    expect(request.arguments, contains('--cookies-from-browser'));
    consultations++;
    await hold?.future;
    if (fail) {
      onOutput?.call((
        channel: OutputChannel.stderr,
        text: 'ERROR: Unable to connect: connection refused $_privateMarker',
      ));
      return const ProcessReport(ProcessOutcome.exited, exitCode: 1);
    }
    onOutput?.call((
      channel: OutputChannel.stdout,
      text: '{"id":"$_videoId","title":"Vídeo sintético","duration":1}',
    ));
    return const ProcessReport(ProcessOutcome.exited, exitCode: 0);
  }
}

final class _FixtureEngineFiles implements EngineFiles {
  const _FixtureEngineFiles();

  @override
  Future<EngineProbe> inspect(
    WindowsPath path, {
    WindowsPath? trustedDirectory,
  }) async => (state: EngineState.available, executable: path);
}

final class _FixtureDiagnostics implements InfrastructureDiagnostics {
  const _FixtureDiagnostics();

  @override
  Future<void> configure(InfrastructurePath key, String? path) =>
      throw StateError('Alteração indevida em fixture visual');

  @override
  Future<InfrastructureReport> inspect({
    ProcessCancellation? cancellation,
  }) async => const InfrastructureReport(
    database: (
      path: r'C:\fixture\perfil.db',
      sqliteVersion: '3.53.4',
      schemaVersion: 14,
      problem: null,
    ),
    settings: null,
    engines: [],
    storage: null,
  );
}
