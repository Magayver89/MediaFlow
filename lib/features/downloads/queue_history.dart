import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database_startup.dart';
import '../../data/sqlite/sqlite_authorized_queue.dart';
import '../../domain/execution/authorized_queue.dart';
import 'execution_controller.dart';

final _historyProvider = FutureProvider.autoDispose
    .family<List<QueueHistoryEvent>, int?>((ref, job) {
      ref.watch(executionTasksProvider);
      final path = ref.watch(infrastructureSettingsProvider).location;
      return SqliteAuthorizedQueue(path).history(job: job);
    }, retry: (_, _) => null);

class QueueHistoryDialog extends ConsumerStatefulWidget {
  const QueueHistoryDialog({super.key, this.job});
  final int? job;

  @override
  ConsumerState<QueueHistoryDialog> createState() => _QueueHistoryDialogState();
}

class _QueueHistoryDialogState extends ConsumerState<QueueHistoryDialog> {
  var _search = '';
  var _event = '';

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(_historyProvider(widget.job));
    return AlertDialog(
      title: const Text('Histórico da fila'),
      content: SizedBox(
        width: 650,
        height: 400,
        child: Column(
          children: [
            TextField(
              decoration: const InputDecoration(
                labelText: 'Pesquisar título, playlist ou lote',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) =>
                  setState(() => _search = value.trim().toLowerCase()),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final (value, label) in [
                  ('', 'Todos'),
                  ('suspended', 'Interrupções'),
                  ('done', 'Concluídos'),
                  ('failed', 'Falhas'),
                  ('recovered', 'Recuperação'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _event == value,
                    onSelected: (_) => setState(() => _event = value),
                  ),
              ],
            ),
            Expanded(
              child: data.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (_, _) =>
                    const Text('Não foi possível carregar o histórico.'),
                data: (rows) {
                  final selected = rows
                      .where(
                        (row) =>
                            _matchesEvent(row.event) &&
                            '${row.title ?? ''} ${row.playlist ?? ''} lote ${row.batch}'
                                .toLowerCase()
                                .contains(_search),
                      )
                      .toList();
                  if (selected.isEmpty) {
                    return const Center(
                      child: Text('Nenhum evento encontrado.'),
                    );
                  }
                  return ListView.builder(
                    itemCount: selected.length,
                    itemBuilder: (context, index) {
                      final row = selected[index];
                      final time = DateTime.fromMillisecondsSinceEpoch(
                        row.recordedAt,
                      );
                      return ListTile(
                        title: Text(
                          [_eventLabel(row.event), ?row.title].join(' · '),
                        ),
                        subtitle: Text(
                          [
                            'Lote ${row.batch}',
                            if (row.position != null) 'Item ${row.position}',
                            if (row.attempt != null) 'Tentativa ${row.attempt}',
                            ?row.encoder,
                            if (row.reusedOrigin) 'Origem reaproveitada',
                            ?row.playlist,
                            ?row.issue?.label,
                            MaterialLocalizations.of(
                              context,
                            ).formatShortDate(time),
                            MaterialLocalizations.of(
                              context,
                            ).formatTimeOfDay(TimeOfDay.fromDateTime(time)),
                          ].join(' · '),
                        ),
                        dense: true,
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    );
  }

  bool _matchesEvent(String event) => switch (_event) {
    '' => true,
    'suspended' =>
      const {
            'suspended',
            'cancelled',
            'itemPaused',
            'itemInterrupted',
            'paused',
          }.contains(event) ||
          event.startsWith('requested_'),
    'recovered' => const {
      'recovered',
      'publicationConfirmed',
      'publicationReopened',
    }.contains(event),
    _ => event == _event,
  };
}

String _eventLabel(String value) => switch (value) {
  'authorized' => 'Autorizado',
  'started' => 'Execução iniciada ou retomada',
  'paused' || 'requested_paused' || 'itemPaused' => 'Pausa',
  'cancelled' || 'requested_cancelled' => 'Cancelamento',
  'itemInterrupted' || 'suspended' || 'requested_interrupted' => 'Interrupção',
  'itemResumed' => 'Retomada individual',
  'transientRetry' => 'Nova tentativa transitória',
  'providerBackoff' => 'Espera solicitada pelo provedor',
  'recovered' => 'Tentativa recuperada',
  'publicationConfirmed' => 'Publicação reconciliada',
  'publicationReopened' => 'Publicação revertida para retomada',
  'done' => 'Concluído',
  'failed' => 'Falha individual',
  'blocked' => 'Bloqueado',
  'drained' => 'Lote encerrado',
  _ => 'Atualização da fila',
};
