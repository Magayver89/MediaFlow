import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/settings/appearance_preference.dart';
import 'appearance_controller.dart';
import 'diagnostics_panel.dart';
import 'conversion_panel.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    AppearancePreference? preference,
  ) async {
    if (preference == null) return;
    try {
      await ref.read(appearanceProvider.notifier).save(preference);
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Não foi possível salvar o tema.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appearanceProvider);
    final theme = Theme.of(context);

    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              headingLevel: 2,
              child: Text('Aparência', style: theme.textTheme.titleLarge),
            ),
            const SizedBox(height: 12),
            Card.outlined(
              margin: EdgeInsets.zero,
              child: appearance.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(20),
                  child: LinearProgressIndicator(
                    semanticsLabel: 'Carregando o tema',
                  ),
                ),
                error: (_, _) => Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Não foi possível carregar o tema.'),
                      TextButton(
                        onPressed: () => ref.invalidate(appearanceProvider),
                        child: const Text('Tentar novamente'),
                      ),
                    ],
                  ),
                ),
                data: (settings) => RadioGroup<AppearancePreference>(
                  groupValue: settings.preference,
                  onChanged: (preference) => _save(context, ref, preference),
                  child: Column(
                    children: [
                      RadioListTile(
                        value: AppearancePreference.system,
                        enabled: !settings.saving,
                        title: const Text('Sistema'),
                        subtitle: const Text('Segue o tema do Windows'),
                      ),
                      RadioListTile(
                        value: AppearancePreference.light,
                        enabled: !settings.saving,
                        title: const Text('Claro'),
                      ),
                      RadioListTile(
                        value: AppearancePreference.dark,
                        enabled: !settings.saving,
                        title: const Text('Escuro'),
                      ),
                      if (settings.saving)
                        const LinearProgressIndicator(
                          semanticsLabel: 'Salvando o tema',
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 28),
            const DiagnosticsPanel(),
            const SizedBox(height: 28),
            const ConversionPanel(),
          ],
        ),
      ),
    );
  }
}
