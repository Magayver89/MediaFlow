import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mediaflow/core/database_startup.dart';
import 'package:mediaflow/core/mediaflow_app.dart';
import 'package:mediaflow/data/file_appearance_repository.dart';
import 'package:mediaflow/data/sqlite/sqlite_infrastructure_settings.dart';
import 'package:mediaflow/domain/settings/appearance_preference.dart';
import 'package:mediaflow/features/settings/appearance_controller.dart';
import 'package:mediaflow/features/settings/settings_page.dart';

import 'p02_native.dart';
import 'p03_native.dart';
import 'p04_native.dart';
import 'p06_native.dart';
import 'p07_native.dart';
import 'p07_visual.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('navega e restaura o tema ao recriar o aplicativo', (
    tester,
  ) async {
    final temporary = await Directory.systemTemp.createTemp('mediaflow-p01-');
    addTearDown(() => temporary.delete(recursive: true));

    Future<void> openSettings() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            infrastructureSettingsProvider.overrideWithValue(
              SqliteInfrastructureSettings(
                File.fromUri(temporary.uri.resolve('data/mediaflow.db')).path,
              ),
            ),
            appearanceRepositoryProvider.overrideWithValue(
              FileAppearanceRepository(temporary),
            ),
          ],
          child: const MediaFlowApp(),
        ),
      );
      await tester.pumpAndSettle();
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MediaFlowApp)),
      );
      await tester.runAsync(() => scope.read(databaseStartupProvider.future));
      expect(find.text('Sua mídia, do seu jeito.'), findsOneWidget);

      final drawerButton = find.byType(DrawerButton);
      if (drawerButton.evaluate().isNotEmpty) {
        await tester.tap(drawerButton);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Configurações'));
      } else {
        final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
        await tester.tap(
          rail.extended
              ? find.text('Configurações')
              : find.byIcon(Icons.settings_outlined),
        );
      }
      await tester.pumpAndSettle();
    }

    await openSettings();
    await tester.tap(find.text('Escuro'));
    await tester.pumpAndSettle();
    expect(
      await FileAppearanceRepository(temporary).read(),
      AppearancePreference.dark,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await openSettings();
    final context = tester.element(find.byType(SettingsPage));
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(
      tester
          .widget<RadioGroup<AppearancePreference>>(
            find.byType(RadioGroup<AppearancePreference>),
          )
          .groupValue,
      AppearancePreference.dark,
    );
  });
  registerP02NativeTests();
  registerP03NativeTests();
  registerP04NativeTests();
  registerP06NativeTests();
  registerP07NativeTests();
  registerP07VisualTests();
}
