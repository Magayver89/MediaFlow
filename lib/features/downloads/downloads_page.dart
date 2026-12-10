import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/execution/execution.dart';
import 'execution_controller.dart';

class DownloadsPage extends ConsumerStatefulWidget {
  const DownloadsPage({super.key});

  @override
  ConsumerState<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends ConsumerState<DownloadsPage> {
  final _selected = <int>{};
  bool _keep = false;

  Future<void> _start(List<int> ids, {int? retryAttempt}) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          retryAttempt == null ? 'Iniciar execução?' : 'Converter novamente?',
        ),
        content: Text(
          retryAttempt != null
              ? 'O MediaFlow verificará as origens preservadas e abrirá uma nova tentativa de conversão.'
              : ids.length == 1
              ? 'A tarefa selecionada será executada.'
              : '${ids.length} tarefas serão executadas uma por vez.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(retryAttempt == null ? 'Iniciar' : 'Converter'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    setState(() => _selected.removeAll(ids));
    await ref
        .read(executionControllerProvider.notifier)
        .start(ids, keepOriginal: _keep, retryAttempt: retryAttempt);
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(executionTasksProvider);
    final run = ref.watch(executionControllerProvider);
    final progress = run.progress;
    final eligible =
        tasks.value?.where((task) => task.runnable).map((task) => task.id) ??
        const <int>[];
    final selected = eligible.where(_selected.contains).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Fila de downloads',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: run.active || selected.isEmpty
                  ? null
                  : () => _start(selected),
              icon: const Icon(Icons.play_arrow),
              label: const Text('Iniciar seleção'),
            ),
            OutlinedButton(
              onPressed:
                  run.active && progress?.stage != ExecutionStage.publishing
                  ? ref.read(executionControllerProvider.notifier).cancel
                  : null,
              child: const Text('Cancelar execução atual'),
            ),
          ],
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Manter os arquivos de origem no staging'),
          value: _keep,
          onChanged: run.active
              ? null
              : (value) => setState(() => _keep = value == true),
        ),
        if (run.message != null)
          Semantics(liveRegion: true, child: Text(run.message!)),
        const SizedBox(height: 8),
        tasks.when(
          skipLoadingOnRefresh: true,
          loading: () => const LinearProgressIndicator(),
          error: (_, _) =>
              const Text('Não foi possível consultar as tarefas registradas.'),
          data: (items) => items.isEmpty
              ? const Text('Nenhuma tarefa registrada.')
              : SizedBox(
                  height: (items.length * 144.0).clamp(165.0, 550.0),
                  child: ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final task = items[index];
                      final runningHere = progress?.jobId == task.id;
                      return _tile(
                        task,
                        runningHere ? progress : null,
                        run.active,
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget _tile(ExecutionTask task, ExecutionProgress? progress, bool busy) {
    var stage = progress?.stage ?? task.stage;
    final orphan =
        progress == null &&
        {
          ExecutionStage.querying,
          ExecutionStage.downloading,
          ExecutionStage.downloadingVideo,
          ExecutionStage.downloadingAudio,
          ExecutionStage.merging,
          ExecutionStage.converting,
          ExecutionStage.validating,
          ExecutionStage.publishing,
        }.contains(stage);
    if (orphan) stage = ExecutionStage.blocked;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _selected.contains(task.id),
              onChanged: busy || !task.runnable
                  ? null
                  : (checked) => setState(() {
                      if (checked == true) {
                        _selected.add(task.id);
                      } else {
                        _selected.remove(task.id);
                      }
                    }),
              title: Text(task.title),
              subtitle: Text(
                [
                  task.profile,
                  stage.label,
                  if (task.height != null) '${task.height}p efetivos',
                  if (task.bitrate != null) '${task.bitrate} kbps efetivos',
                  if (task.subtitlesPending) 'Legendas pendentes para a P05',
                ].join(' · '),
              ),
            ),
            if (task.plannedPath != null) SelectableText(task.plannedPath!),
            if (task.publishedPath != null &&
                task.publishedPath != task.plannedPath)
              SelectableText(task.publishedPath!),
            if (task.publishedPath != null) const Text('Arquivo publicado'),
            if (progress != null) ...[
              LinearProgressIndicator(
                value: progress.stage == ExecutionStage.done
                    ? 1
                    : progress.fraction,
              ),
              Text(
                [
                  if (progress.fraction != null)
                    '${(progress.fraction! * 100).floor()}% da etapa',
                  if (progress.bytes != null) _bytes(progress.bytes!),
                  if (progress.total != null) 'de ${_bytes(progress.total!)}',
                  if (progress.speed != null)
                    '${_bytes(progress.speed!.round())}/s',
                  if (progress.secondsRemaining != null)
                    'ETA ${progress.secondsRemaining}s',
                ].join(' · '),
              ),
              if (progress.conversion case final conversion?)
                Text(
                  [
                    conversion.encoder == 'copy'
                        ? 'Remux de vídeo'
                        : conversion.encoder,
                    ?conversion.gpu,
                    if (conversion.profile != null) conversion.profile!.label,
                    if (conversion.fps != null)
                      '${conversion.fps!.toStringAsFixed(1)} FPS',
                    if (conversion.speed != null)
                      '${conversion.speed!.toStringAsFixed(2)}×',
                    '${conversion.elapsedSeconds}s decorridos',
                    if (conversion.etaSeconds != null)
                      '${conversion.etaSeconds}s restantes',
                  ].join(' · '),
                ),
            ],
            if (orphan)
              const Text(
                'A tarefa está ativa em outra instância ou precisa de revisão.',
              ),
            if (progress == null && task.issue != null)
              Text([task.issue!.label, ?task.detail].join(' · ')),
            if (progress == null)
              for (final warning in task.warnings) Text(warning),
            if (progress == null &&
                (orphan || task.issue != null) &&
                task.stagingPath != null)
              SelectableText('Pasta da tentativa: ${task.stagingPath}'),
            if (task.runnable)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: busy ? null : () => _start([task.id]),
                  child: const Text('Iniciar tarefa'),
                ),
              ),
            if (task.retryAttempt case final attempt? when progress == null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: busy
                      ? null
                      : () => _start([task.id], retryAttempt: attempt),
                  child: const Text('Tentar converter novamente'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _bytes(int value) => '${(value / 1048576).toStringAsFixed(1)} MiB';
