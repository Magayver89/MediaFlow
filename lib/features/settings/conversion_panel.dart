import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database_startup.dart';
import '../../domain/execution/conversion_preferences.dart';
import '../../domain/execution/queue_limits.dart';
import '../../domain/infrastructure/infrastructure_settings.dart';
import '../../services/engines/engine_manager.dart';
import '../../services/engines/windows_engine_files.dart';
import '../../services/execution/encoder_diagnostics.dart';
import '../../services/execution/encoder_selection.dart';
import '../../services/process/process_runner.dart';
import '../../services/process/windows_process_runner.dart';

class ConversionPanel extends ConsumerStatefulWidget {
  const ConversionPanel({super.key});

  @override
  ConsumerState<ConversionPanel> createState() => _ConversionPanelState();
}

class _ConversionPanelState extends ConsumerState<ConversionPanel> {
  ConversionPreferences? _settings;
  QueueLimits? _limits;
  EncoderReport? _report;
  ProcessCancellation? _probe;
  bool _saving = false;
  String? _error;

  Future<void> _load() async {
    if (_settings != null) return;
    try {
      final repository = ref.read(infrastructureSettingsProvider);
      final (value, limits) = await (
        repository.loadConversion(),
        repository.loadQueueLimits(),
      ).wait;
      if (mounted) {
        setState(() {
          _settings = value;
          _limits = limits;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível ler as preferências.');
      }
    }
  }

  Future<void> _saveLimits(QueueLimits updated) async {
    if (_saving || _probe != null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(infrastructureSettingsProvider).saveQueueLimits(updated);
      if (mounted) setState(() => _limits = updated);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível salvar os limites da fila.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save(ConversionPreferences updated) async {
    if (_saving || _probe != null) return;
    final previous = _settings;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(infrastructureSettingsProvider).saveConversion(updated);
      if (mounted) {
        setState(() {
          _settings = updated;
          if (previous?.profile != updated.profile) _report = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível salvar as preferências.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _test() async {
    final profile = _settings?.profile;
    if (profile == null || _probe != null) return;
    final signal = ProcessCancellation();
    setState(() {
      _probe = signal;
      _report = null;
      _error = null;
    });
    try {
      final settings = await ref.read(infrastructureSettingsProvider).load();
      final runner = WindowsProcessRunner();
      final engines = EngineManager(runner, const WindowsEngineFiles());
      final ffmpeg = (await engines.resolveEngine(
        EngineKind.ffmpeg,
        settings,
      )).executable;
      final ffprobe = (await engines.resolveEngine(
        EngineKind.ffprobe,
        settings,
      )).executable;
      if (ffmpeg == null || ffprobe == null) {
        if (mounted) {
          setState(
            () => _error =
                'Configure o FFmpeg e o FFprobe no Diagnóstico do sistema.',
          );
        }
        return;
      }
      final tested = await EncoderDiagnostics(
        runner,
      ).inspect(ffmpeg, ffprobe, signal, profile: profile);
      if (mounted && !signal.isCancelled) setState(() => _report = tested);
    } catch (_) {
      if (mounted && !signal.isCancelled) {
        setState(() => _error = 'Não foi possível verificar os encoders.');
      }
    } finally {
      if (mounted) setState(() => _probe = null);
    }
  }

  @override
  void dispose() {
    _probe?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = _settings;
    final limits = _limits;
    final effective = limits?.effective(
      cpuOnly: options?.encoder == VideoEncoder.cpu,
      logicalProcessors: Platform.numberOfProcessors,
    );
    final report = _report;
    final busy = _saving || _probe != null;
    final devices = <String, String>{
      if (options != null && report != null)
        for (final row in report.encoders)
          if (row.candidate.encoder == options.encoder &&
              row.status == EncoderStatus.available)
            ?row.candidate.device:
                row.candidate.label ?? 'Dispositivo validado',
    };
    if (options?.device case final device?) {
      devices.putIfAbsent(device, () => 'Dispositivo salvo');
    }
    return Card.outlined(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        title: const Text('Desempenho e conversão'),
        onExpansionChanged: (open) {
          if (open) _load();
        },
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error case final error?) Text(error),
          if (options == null)
            TextButton(
              onPressed: _load,
              child: const Text('Carregar preferências'),
            ),
          if (options != null) ...[
            if (limits != null) ...[
              _limit(
                'Downloads simultâneos',
                limits.downloads,
                busy,
                (value) => _saveLimits(
                  QueueLimits(downloads: value, processing: limits.processing),
                ),
              ),
              const SizedBox(height: 8),
              _limit(
                'Conversões simultâneas',
                limits.processing,
                busy,
                (value) => _saveLimits(
                  QueueLimits(downloads: limits.downloads, processing: value),
                ),
              ),
              if (effective?.processing != limits.processing)
                Text(
                  'Conversões efetivas no próximo lote: ${effective!.processing}.',
                ),
              const Text('Os limites valem para o próximo lote autorizado.'),
              const SizedBox(height: 14),
            ],
            DropdownButtonFormField<VideoEncoder>(
              key: ValueKey(options.encoder),
              initialValue: options.encoder,
              decoration: const InputDecoration(labelText: 'Encoder de vídeo'),
              items: [
                for (final encoder in VideoEncoder.values)
                  DropdownMenuItem(value: encoder, child: Text(encoder.label)),
              ],
              onChanged: busy
                  ? null
                  : (value) => _save(
                      ConversionPreferences(
                        encoder: value!,
                        profile: options.profile,
                        preferRemux: options.preferRemux,
                        cpuFallback: options.cpuFallback,
                      ),
                    ),
            ),
            if (options.encoder.vendor != null && devices.isNotEmpty)
              DropdownButtonFormField<String>(
                key: ValueKey(options.device),
                initialValue: options.device ?? '',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Dispositivo'),
                items: [
                  const DropdownMenuItem(value: '', child: Text('Automático')),
                  for (final entry in devices.entries)
                    DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: busy
                    ? null
                    : (value) => _save(
                        ConversionPreferences(
                          encoder: options.encoder,
                          profile: options.profile,
                          preferRemux: options.preferRemux,
                          cpuFallback: options.cpuFallback,
                          device: value == '' ? null : value,
                        ),
                      ),
              ),
            DropdownButtonFormField<PerformanceProfile>(
              key: ValueKey(options.profile),
              initialValue: options.profile,
              decoration: const InputDecoration(
                labelText: 'Perfil de desempenho',
              ),
              items: [
                for (final profile in PerformanceProfile.values)
                  DropdownMenuItem(value: profile, child: Text(profile.label)),
              ],
              onChanged: busy
                  ? null
                  : (value) => _save(
                      ConversionPreferences(
                        encoder: options.encoder,
                        profile: value!,
                        preferRemux: options.preferRemux,
                        cpuFallback: options.cpuFallback,
                        device: options.device,
                      ),
                    ),
            ),
            SwitchListTile(
              title: const Text('Preferir remux quando compatível'),
              value: options.preferRemux,
              onChanged: busy
                  ? null
                  : (value) => _save(
                      ConversionPreferences(
                        encoder: options.encoder,
                        profile: options.profile,
                        preferRemux: value,
                        cpuFallback: options.cpuFallback,
                        device: options.device,
                      ),
                    ),
            ),
            SwitchListTile(
              title: const Text('Usar CPU se a aceleração falhar'),
              value: options.cpuFallback,
              onChanged: busy
                  ? null
                  : (value) => _save(
                      ConversionPreferences(
                        encoder: options.encoder,
                        profile: options.profile,
                        preferRemux: options.preferRemux,
                        cpuFallback: value,
                        device: options.device,
                      ),
                    ),
            ),
            if (_probe != null) const LinearProgressIndicator(),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: busy ? null : _test,
                  child: const Text('Testar encoders'),
                ),
                if (_probe != null)
                  TextButton(
                    onPressed: _probe!.cancel,
                    child: const Text('Cancelar teste'),
                  ),
              ],
            ),
          ],
          if (report != null) ...[
            if (!report.inventoryAvailable)
              const Text(
                'O inventário gráfico do Windows não está disponível.',
              ),
            for (final gpu in report.adapters)
              ListTile(
                title: Text(gpu.model),
                subtitle: Text(
                  [
                    switch (gpu.vendor) {
                      '10de' => 'NVIDIA',
                      '8086' => 'Intel',
                      '1002' => 'AMD',
                      _ => 'Fabricante desconhecido',
                    },
                    if (gpu.kind != null) gpu.kind!,
                    if (gpu.driver != null) 'Driver ${gpu.driver}',
                  ].join(' · '),
                ),
              ),
            for (final result in report.encoders)
              ListTile(
                title: Text(
                  [
                    result.candidate.encoder.label,
                    ?result.candidate.label,
                  ].join(' · '),
                ),
                subtitle: Text(
                  [result.status.label, ?result.detail].join(' · '),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _limit(String label, int current, bool busy, ValueChanged<int> set) =>
      DropdownButtonFormField<int>(
        key: ValueKey((label, current)),
        initialValue: current,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: [
          for (var limit = 1; limit <= 5; limit++)
            DropdownMenuItem(value: limit, child: Text('$limit')),
        ],
        onChanged: busy
            ? null
            : (value) {
                if (value != null) set(value);
              },
      );
}
