import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/technical_services.dart';
import '../../core/windows_path.dart';
import '../../domain/infrastructure/technical_log.dart';
import '../../services/execution/windows_publication.dart';

typedef _Filter = ({
  LogLevel? level,
  LogComponent? component,
  String search,
  int offset,
});
const _pageSize = 30;
final _logPage = FutureProvider.autoDispose.family<List<TechnicalLog>, _Filter>(
  (ref, filter) => ref
      .watch(technicalLogProvider)
      .page(
        level: filter.level,
        component: filter.component,
        search: filter.search,
        offset: filter.offset,
        limit: _pageSize + 1,
      ),
  retry: (_, _) => null,
);

class TechnicalLogsPanel extends ConsumerStatefulWidget {
  const TechnicalLogsPanel({super.key});

  @override
  ConsumerState<TechnicalLogsPanel> createState() => _TechnicalLogsPanelState();
}

class _TechnicalLogsPanelState extends ConsumerState<TechnicalLogsPanel> {
  LogLevel? _level;
  LogComponent? _component;
  String _search = '';
  int _offset = 0;
  bool _open = false;
  bool _busy = false;
  String? _status;

  Future<void> _act(Future<String?> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final message = await work();
      if (mounted) _status = message;
    } catch (_) {
      if (mounted) _status = 'Não foi possível concluir a operação de logs.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _export(String text) async {
    final proceed = await _confirm(
      'Exportar a página de logs?',
      'O relatório inclui data, hora, nível, componente, operação, resultado e, quando disponíveis, duração e código de saída. Selecione um arquivo novo.',
    );
    if (!proceed || !mounted) return null;
    const picker = MethodChannel('mediaflow/windows_paths');
    final selected = await picker.invokeMethod<String>('saveDiagnosticText');
    if (selected == null) return null;
    final path = WindowsPath.parse(selected, localOnly: true);
    if (p.windows.extension(path.value).toLowerCase() != '.txt') {
      return 'Selecione um arquivo de texto com extensão .txt.';
    }
    await withPinnedUpdateDirectory(
      WindowsPath.parse(p.windows.dirname(path.value), localOnly: true),
      (_) => writeNewLocalFile(path, Stream.value(utf8.encode('$text\n'))),
    );
    return 'Relatório sanitizado salvo.';
  }

  Future<bool> _confirm(String title, String detail) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirmar'),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final filter = (
      level: _level,
      component: _component,
      search: _search,
      offset: _offset,
    );
    final page = _open ? ref.watch(_logPage(filter)) : null;
    final rows =
        page?.value?.take(_pageSize).toList() ?? const <TechnicalLog>[];
    final display = rows.map(renderTechnicalLog).join('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Diagnóstico e logs',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        Card.outlined(
          margin: EdgeInsets.zero,
          child: ExpansionTile(
            maintainState: true,
            title: const Text('Registros técnicos'),
            subtitle: const Text('Até 3.000 registros dos últimos 30 dias'),
            onExpansionChanged: (open) => setState(() => _open = open),
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      maxLength: 100,
                      decoration: const InputDecoration(
                        labelText: 'Pesquisar nos logs',
                      ),
                      onSubmitted: (value) => setState(() {
                        _search = value;
                        _offset = 0;
                      }),
                    ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: 155,
                          child: DropdownButtonFormField<LogLevel>(
                            initialValue: _level,
                            decoration: const InputDecoration(
                              labelText: 'Nível',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: null,
                                child: Text('Todos'),
                              ),
                              for (final level in LogLevel.values)
                                DropdownMenuItem(
                                  value: level,
                                  child: Text(level.label),
                                ),
                            ],
                            onChanged: (value) => setState(() {
                              _level = value;
                              _offset = 0;
                            }),
                          ),
                        ),
                        SizedBox(
                          width: 180,
                          child: DropdownButtonFormField<LogComponent>(
                            initialValue: _component,
                            decoration: const InputDecoration(
                              labelText: 'Componente',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: null,
                                child: Text('Todos'),
                              ),
                              for (final item in LogComponent.values)
                                DropdownMenuItem(
                                  value: item,
                                  child: Text(item.label),
                                ),
                            ],
                            onChanged: (value) => setState(() {
                              _component = value;
                              _offset = 0;
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (page?.isLoading == true)
                      const LinearProgressIndicator()
                    else if (page?.hasError == true)
                      const Text('Não foi possível carregar os logs.')
                    else if (rows.isEmpty)
                      const Text(
                        'Nenhum registro para os filtros selecionados.',
                      )
                    else
                      SelectableText(display),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: _offset == 0
                              ? null
                              : () => setState(() => _offset -= _pageSize),
                          child: const Text('Anterior'),
                        ),
                        TextButton(
                          onPressed: (page?.value?.length ?? 0) <= _pageSize
                              ? null
                              : () => setState(() => _offset += _pageSize),
                          child: const Text('Próxima'),
                        ),
                        TextButton(
                          onPressed: () => ref.invalidate(_logPage(filter)),
                          child: const Text('Atualizar'),
                        ),
                        OutlinedButton(
                          onPressed: _busy || rows.isEmpty
                              ? null
                              : () => _act(() async {
                                  await Clipboard.setData(
                                    ClipboardData(text: display),
                                  );
                                  return 'Página de logs copiada.';
                                }),
                          child: const Text('Copiar página'),
                        ),
                        OutlinedButton(
                          onPressed: _busy || rows.isEmpty
                              ? null
                              : () => _act(() => _export(display)),
                          child: const Text('Exportar página'),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => _act(() async {
                                  if (!await _confirm(
                                        'Limpar logs técnicos?',
                                        'Os registros técnicos serão removidos. O histórico da fila será preservado.',
                                      ) ||
                                      !mounted) {
                                    return null;
                                  }
                                  await ref.read(technicalLogProvider).clear();
                                  if (mounted) {
                                    _offset = 0;
                                    ref.invalidate(_logPage);
                                  }
                                  return 'Logs técnicos removidos.';
                                }),
                          child: const Text('Limpar logs'),
                        ),
                      ],
                    ),
                    if (_status case final status?)
                      Semantics(liveRegion: true, child: Text(status)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
