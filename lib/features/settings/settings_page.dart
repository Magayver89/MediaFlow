import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/settings/appearance_preference.dart';
import '../../core/desktop_preferences.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../services/infrastructure/infrastructure_diagnostics.dart';
import '../catalog/catalog_providers.dart';
import 'appearance_controller.dart';
import 'diagnostics_panel.dart';
import 'conversion_panel.dart';
import 'access_panel.dart';
import 'technical_logs_panel.dart';
import 'updates_panel.dart';
import 'desktop_preferences_panel.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({this.onFinishSetup, super.key});

  final void Function({required bool openHome})? onFinishSetup;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _diagnostics = GlobalKey<DiagnosticsPanelState>();
  final _updates = GlobalKey();
  InfrastructureReport? _setupReport;

  String _status(EngineKind kind) => engineDiagnosticLabel(
    _setupReport?.engines.where((engine) => engine.kind == kind).firstOrNull,
  );

  Future<void> _show(GlobalKey key) async {
    final target = key.currentContext;
    if (target == null) return;
    await Scrollable.ensureVisible(target, duration: Duration.zero);
  }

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
  Widget build(BuildContext context) {
    final appearance = ref.watch(appearanceProvider);
    final theme = Theme.of(context);
    final destination = widget.onFinishSetup == null
        ? null
        : ref.watch(defaultCatalogDestinationProvider).asData?.value;

    return Align(
      alignment: Alignment.topLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.onFinishSetup case final finish?) ...[
              Semantics(
                headingLevel: 2,
                child: Text(
                  'Configuração inicial',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: 8),
              const Text('Prepare os motores e a pasta de destino.'),
              const SizedBox(height: 12),
              Card.outlined(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Motores de mídia',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      for (final kind in EngineKind.values)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(child: Text(kind.label)),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  _status(kind),
                                  textAlign: TextAlign.end,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            onPressed: () => _show(_updates),
                            child: const Text('Instalar motores'),
                          ),
                          OutlinedButton(
                            onPressed: () => _show(_diagnostics),
                            child: const Text('Usar motores existentes'),
                          ),
                          OutlinedButton(
                            onPressed: () async {
                              await _show(_diagnostics);
                              await _diagnostics.currentState
                                  ?.verifyEnvironment();
                            },
                            child: const Text('Verificar ambiente'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card.outlined(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pasta de destino',
                        style: theme.textTheme.titleMedium,
                      ),
                      if (destination != null)
                        SelectableText(destination.value),
                      OutlinedButton(
                        onPressed: () =>
                            _diagnostics.currentState?.chooseDestination(),
                        child: const Text('Escolher pasta de destino'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: () => finish(openHome: true),
                    child: const Text('Configurar depois'),
                  ),
                  FilledButton(
                    onPressed: () => finish(openHome: false),
                    child: const Text('Concluir configuração'),
                  ),
                ],
              ),
              const SizedBox(height: 28),
            ],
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
            if (ref.watch(desktopSessionEnabledProvider)) ...[
              const SizedBox(height: 28),
              const DesktopPreferencesPanel(),
            ],
            const SizedBox(height: 28),
            DiagnosticsPanel(
              key: _diagnostics,
              onReport: widget.onFinishSetup == null
                  ? null
                  : (result) => setState(() => _setupReport = result),
            ),
            const SizedBox(height: 10),
            const _StagingCleanup(),
            const SizedBox(height: 28),
            const ConversionPanel(),
            const SizedBox(height: 28),
            const AccessPanel(),
            const SizedBox(height: 28),
            const TechnicalLogsPanel(),
            const SizedBox(height: 28),
            UpdatesPanel(key: _updates),
          ],
        ),
      ),
    );
  }
}

class _StagingCleanup extends ConsumerStatefulWidget {
  const _StagingCleanup();

  @override
  ConsumerState<_StagingCleanup> createState() => _StagingCleanupState();
}

class _StagingCleanupState extends ConsumerState<_StagingCleanup> {
  bool _busy = false;
  String? _result;

  Future<void> _clean() async {
    setState(() => _busy = true);
    try {
      final result = await ref.read(mediaMaintenanceProvider).cleanStaging();
      _result = result.busy
          ? 'Aguarde o término da execução para limpar pastas temporárias.'
          : '${result.removed} pastas removidas · ${result.preserved} preservadas · ${result.unverified} sem comprovação';
    } catch (_) {
      _result = 'Não foi possível verificar as pastas temporárias.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      OutlinedButton(
        onPressed: _busy ? null : _clean,
        child: const Text('Limpar pastas temporárias'),
      ),
      if (_result case final result?)
        Semantics(liveRegion: true, child: Text(result)),
    ],
  );
}
