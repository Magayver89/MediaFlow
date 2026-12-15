import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/desktop_preferences.dart';
import '../../domain/settings/desktop_preference.dart';

class DesktopPreferencesPanel extends ConsumerStatefulWidget {
  const DesktopPreferencesPanel({super.key});

  @override
  ConsumerState<DesktopPreferencesPanel> createState() =>
      _DesktopPreferencesPanelState();
}

class _DesktopPreferencesPanelState
    extends ConsumerState<DesktopPreferencesPanel> {
  bool _saving = false;

  Future<void> _save(DesktopPreference option, bool enabled) async {
    setState(() => _saving = true);
    try {
      await ref.read(desktopPreferencesProvider.notifier).save(option, enabled);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              option == DesktopPreference.clipboard && !enabled
                  ? 'O monitor foi desligado nesta sessão. A preferência não pôde ser salva.'
                  : 'Não foi possível salvar a preferência.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preferences = ref.watch(desktopPreferencesProvider);
    final clipboardOwner = ref.watch(clipboardOwnerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          headingLevel: 2,
          child: Text(
            'Comportamento do aplicativo',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 12),
        Card.outlined(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              if (preferences.hasError)
                TextButton(
                  onPressed: () => ref.invalidate(desktopPreferencesProvider),
                  child: const Text(
                    'Tentar carregar as preferências novamente',
                  ),
                )
              else
                for (final option in DesktopPreference.values)
                  SwitchListTile(
                    title: Text(option.label),
                    subtitle: Text(switch (option) {
                      DesktopPreference.clipboard =>
                        clipboardOwner
                            ? 'Sugere links do YouTube para revisão.'
                            : 'Disponível na janela que controla o monitor.',
                      DesktopPreference.minimize =>
                        'Mantém a fila ativa com a janela oculta.',
                      DesktopPreference.notifications =>
                        'Mostra resumos da fila nas notificações do Windows.',
                    }),
                    value:
                        (option != DesktopPreference.clipboard ||
                            clipboardOwner) &&
                        (preferences.asData?.value.contains(option) ?? false),
                    onChanged:
                        preferences.asData == null ||
                            _saving ||
                            (option == DesktopPreference.clipboard &&
                                !clipboardOwner)
                        ? null
                        : (value) => _save(option, value),
                  ),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Ctrl+L foca o link · Ctrl+F foca a pesquisa · '
                    'Enter consulta o link · Esc fecha o diálogo',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
