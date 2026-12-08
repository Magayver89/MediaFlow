import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/sqlite/media_database.dart';
import '../../data/sqlite/sqlite_infrastructure_settings.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/infrastructure/infrastructure_diagnostics.dart';
import '../../services/infrastructure/windows_storage_probe.dart';
import '../../services/process/process_runner.dart';
import '../../services/process/windows_process_runner.dart';

final infrastructureDiagnosticsProvider = Provider<InfrastructureDiagnostics>(
  (ref) => LocalInfrastructureDiagnostics(
    SqliteInfrastructureSettings.windows(),
    EngineManager(WindowsProcessRunner(), const WindowsEngineFiles()),
    const WindowsStorageProbe(),
  ),
);

const _pathPicker = MethodChannel('mediaflow/windows_paths');

class DiagnosticsPanel extends ConsumerStatefulWidget {
  const DiagnosticsPanel({super.key});

  @override
  ConsumerState<DiagnosticsPanel> createState() => _DiagnosticsPanelState();
}

class _DiagnosticsPanelState extends ConsumerState<DiagnosticsPanel> {
  InfrastructureReport? _report;
  String? _error;
  ProcessCancellation? _running;

  @override
  void dispose() {
    _running?.cancel();
    super.dispose();
  }

  Future<void> _execute({
    Future<bool> Function(InfrastructureDiagnostics)? configure,
  }) async {
    if (_running != null) return;
    final cancellation = ProcessCancellation();
    setState(() {
      _running = cancellation;
      _error = null;
    });
    try {
      final service = ref.read(infrastructureDiagnosticsProvider);
      if (configure != null && !await configure(service)) return;
      final result = await service.inspect(cancellation: cancellation);
      if (mounted) setState(() => _report = result);
    } on FormatException {
      if (mounted) {
        setState(
          () => _error =
              'O caminho selecionado não é válido para esta configuração.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível concluir o diagnóstico.');
      }
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  Future<void> _pick(InfrastructurePath key, {bool clear = false}) => _execute(
    configure: (service) async {
      final folder =
          key == InfrastructurePath.destination ||
          key == InfrastructurePath.engineDirectory;
      final path = clear
          ? null
          : await _pathPicker.invokeMethod<String>(
              folder ? 'pickDirectory' : 'pickExecutable',
            );
      if (!mounted || (!clear && path == null)) return false;
      if (!clear && key == InfrastructurePath.engineDirectory) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Confiar nesta pasta de motores?'),
            content: const Text(
              'O diagnóstico executará os motores encontrados nesta pasta para consultar suas versões. Selecione apenas uma pasta sob seu controle, com componentes de fontes oficiais.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Confiar e salvar'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return false;
      }
      await service.configure(key, path);
      return true;
    },
  );

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final enabled = _running == null;
    final configured = report?.settings?.paths ?? const {};
    final status = report?.database;
    final storage = report?.storage;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          headingLevel: 2,
          child: Text(
            'Diagnóstico do sistema',
            style: Theme.of(context).textTheme.titleLarge,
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
                if (report != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      report.ready
                          ? 'Ambiente disponível'
                          : 'Ambiente requer atenção',
                    ),
                  ),
                if (_error != null)
                  Semantics(liveRegion: true, child: Text(_error!)),
                if (!enabled)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Executando diagnóstico',
                  ),
                const SizedBox(height: 8),
                FilledButton.tonal(
                  onPressed: enabled ? _execute : null,
                  child: Text(
                    report == null
                        ? 'Executar diagnóstico'
                        : 'Executar novamente',
                  ),
                ),
                if (status != null) ...[
                  const Divider(),
                  Text(
                    'SQLite',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(switch (status.problem) {
                    null => 'Disponível',
                    DatabaseProblem.corrupt => 'Banco corrompido',
                    DatabaseProblem.busy => 'Banco ocupado',
                    DatabaseProblem.incompatible => 'Banco incompatível',
                    DatabaseProblem.unavailable => 'Banco indisponível',
                  }),
                  SelectableText(status.path),
                  if (status.schemaVersion != null)
                    Text(
                      'SQLite ${status.sqliteVersion} · Migração ${status.schemaVersion}',
                    ),
                ],
                const Divider(),
                _pathRow(
                  'Destino',
                  InfrastructurePath.destination,
                  configured[InfrastructurePath.destination]?.value,
                  enabled,
                ),
                if (storage != null) ...[
                  Text(switch (storage.state) {
                    StorageState.notConfigured =>
                      'Gravação ainda não verificada',
                    StorageState.writable => 'Gravação permitida',
                    StorageState.missing => 'Destino ausente',
                    StorageState.denied => 'Gravação sem permissão',
                    StorageState.unavailable => 'Gravação indisponível',
                  }),
                  Text(
                    storage.availableBytes == null
                        ? 'Espaço disponível desconhecido'
                        : 'Espaço disponível: ${(storage.availableBytes! / (1024 * 1024)).toStringAsFixed(1)} MiB',
                  ),
                ],
                const Divider(),
                _pathRow(
                  'Pasta confiável de motores',
                  InfrastructurePath.engineDirectory,
                  configured[InfrastructurePath.engineDirectory]?.value,
                  enabled,
                ),
                for (final kind in EngineKind.values) ...[
                  const SizedBox(height: 12),
                  _engineRow(
                    kind,
                    report?.engines
                        .where((engine) => engine.kind == kind)
                        .firstOrNull,
                    enabled,
                    configured[InfrastructurePath.values.byName(kind.name)]
                        ?.value,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _pathRow(
    String label,
    InfrastructurePath key,
    String? path,
    bool enabled, {
    String? candidate,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      if ((path ?? candidate) != null) SelectableText((path ?? candidate)!),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
            onPressed: enabled ? () => _pick(key) : null,
            child: Text('Selecionar $label'),
          ),
          if (path != null)
            TextButton(
              onPressed: enabled ? () => _pick(key, clear: true) : null,
              child: Text('Limpar $label'),
            ),
        ],
      ),
    ],
  );

  Widget _engineRow(
    EngineKind kind,
    EngineStatus? status,
    bool enabled,
    String? manual,
  ) {
    final label = switch (status?.state) {
      null => 'Aguardando diagnóstico',
      EngineState.available => 'Disponível · ${status!.version!}',
      EngineState.missing => 'Componente ausente',
      EngineState.invalid => 'Executável inválido',
      EngineState.incompatible => 'Componente incompatível',
      EngineState.permissionDenied => 'Permissão negada',
      EngineState.timedOut => 'Tempo limite excedido',
      EngineState.executionError => 'Erro de execução',
      EngineState.cancelled => 'Diagnóstico cancelado',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _pathRow(
          kind.label,
          InfrastructurePath.values.byName(kind.name),
          manual,
          enabled,
          candidate: status?.path,
        ),
        Text(label),
      ],
    );
  }
}
