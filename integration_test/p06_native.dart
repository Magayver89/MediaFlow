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
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/data/sqlite/sqlite_technical_log.dart';
import 'package:mediaflow/domain/infrastructure/technical_log.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/features/settings/updates_panel.dart';
import 'package:mediaflow/services/infrastructure/official_releases.dart';
import 'package:mediaflow/services/process/process_runner.dart';
import 'package:path/path.dart' as p;

final class _FixtureReleases implements ReleaseSource {
  bool showAppRelease = false;

  @override
  Future<OfficialRelease?> latest(
    UpdateComponent component,
    ProcessCancellation signal,
  ) async => showAppRelease && component == UpdateComponent.mediaFlow
      ? (
          component: component,
          version: '0.1.1',
          tag: 'v0.1.1',
          publishedAt: DateTime.utc(2026, 12, 15),
          asset: 'MediaFlow-Windows-x64.zip',
          sha256: 'a' * 64,
          size: 1024,
        )
      : null;

  @override
  Future<void> download(
    OfficialRelease release,
    File output,
    ProcessCancellation signal,
    void Function(int, int) progress,
  ) => throw StateError('Download indevido em fixture visual');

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
      final target = Platform.environment['MEDIAFLOW_P06_SCREENSHOTS'];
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

      Future<void> capture(String label) async {
        expect(tester.takeException(), isNull);
        if (target == null) return;
        final image =
            await (key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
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
}
