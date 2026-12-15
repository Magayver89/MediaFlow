import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/settings/appearance_preference.dart';
import '../features/settings/appearance_controller.dart';
import 'app_shell.dart';
import 'app_theme.dart';
import 'database_startup.dart';

class MediaFlowApp extends ConsumerWidget {
  const MediaFlowApp({this.home, this.firstRun = false, super.key});

  final Widget? home;
  final bool firstRun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appearanceProvider).asData?.value.preference;

    return MaterialApp(
      title: 'MediaFlow',
      debugShowCheckedModeBanner: false,
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: switch (appearance ?? AppearancePreference.system) {
        AppearancePreference.system => ThemeMode.system,
        AppearancePreference.light => ThemeMode.light,
        AppearancePreference.dark => ThemeMode.dark,
      },
      home: home ?? _StartupShell(firstRun: firstRun),
    );
  }
}

class _StartupShell extends ConsumerWidget {
  const _StartupShell({required this.firstRun});

  final bool firstRun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(databaseStartupProvider, (_, next) {
      if (!next.hasError && next.asData?.value.problem == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Não foi possível inicializar o SQLite. Consulte o diagnóstico em Configurações.',
          ),
        ),
      );
    });
    return AppShell(firstRun: firstRun);
  }
}
