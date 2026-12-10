import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/workspace.dart';
import '../../domain/catalog/youtube_link.dart';
import '../../domain/execution/execution.dart';
import '../../domain/persistence/job_repository.dart';
import '../../services/catalog/youtube_metadata_service.dart';
import '../../services/process/process_runner.dart';
import '../downloads/execution_controller.dart';
import '../downloads/execution_details.dart';
import 'catalog_providers.dart';
import 'workspace_dialogs.dart';
import 'output_editor.dart';

class CatalogPanel extends ConsumerStatefulWidget {
  const CatalogPanel({super.key});
  @override
  ConsumerState<CatalogPanel> createState() => _CatalogPanelState();
}

class _CatalogPanelState extends ConsumerState<CatalogPanel> {
  final _link = TextEditingController();
  final _markedJobs = <int>{};
  final _plans = <int, PlannedItem>{};
  var _search = '';
  var _busy = false;
  var _showingPreview = false;
  String? _message;
  ProcessCancellation? _query;

  @override
  void dispose() {
    _query?.cancel();
    _link.dispose();
    super.dispose();
  }

  Future<void> _change(
    Future<void> Function(WorkspaceRepository) change, {
    bool resetPreview = true,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await change(ref.read(workspaceRepositoryProvider));
      if (!mounted) return;
      await _refresh();
      if (mounted && resetPreview) _plans.clear();
    } catch (_) {
      if (mounted) _message = 'Não foi possível salvar a lista de trabalho.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    ref.invalidate(workspaceProvider);
    await ref.read(workspaceProvider.future);
  }

  Future<void> _consult() async {
    if (_query != null || _busy) return;
    try {
      final link = YoutubeLink.parse(_link.text);
      final kind = link.isMixed
          ? await showDialog<QueryKind>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('O link contém vídeo e playlist'),
                content: const Text('Escolha o que deseja consultar.'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Voltar'),
                  ),
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context, QueryKind.video),
                    child: const Text('Apenas o vídeo'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, QueryKind.playlist),
                    child: const Text('Playlist completa'),
                  ),
                ],
              ),
            )
          : link.videoId != null
          ? QueryKind.video
          : QueryKind.playlist;
      if (!mounted || kind == null || _query != null || _busy) return;
      await _retrieve(link, kind, append: true);
    } on LinkFailure catch (error) {
      setState(
        () => _message = error.problem == LinkProblem.domain
            ? 'O domínio informado não é autorizado para esta consulta.'
            : 'Informe um link válido de vídeo ou playlist do YouTube.',
      );
    }
  }

  Future<CatalogResult?> _retrieve(
    YoutubeLink link,
    QueryKind kind, {
    required bool append,
  }) async {
    final cancellation = ProcessCancellation();
    setState(() {
      _query = cancellation;
      _busy = true;
      _message = null;
    });
    final service = ref.read(metadataServiceProvider);
    final catalog = ref.read(catalogRepositoryProvider);
    final workspace = ref.read(workspaceRepositoryProvider);
    try {
      final metadata = await service.query(link, kind, cancellation);
      if (cancellation.isCancelled || !mounted) {
        throw const QueryFailure(QueryProblem.cancelled);
      }
      final result = await catalog.saveMetadata(metadata);
      if (append) {
        final count = await workspace.append(result);
        if (mounted) {
          _message = [
            '$count novos na lista',
            if (count < result.items.length)
              '${result.items.length - count} já presentes',
            if (result.omittedPositions > 0)
              '${result.omittedPositions} posições sem dados',
            if (result.playlistId != null && result.knownCount == null)
              'total da origem desconhecido',
          ].join(' · ');
        }
      } else {
        await workspace.updateVideo(result.items.single.video);
      }
      if (mounted) {
        await _refresh();
        if (mounted) _plans.clear();
      }
      return result;
    } on QueryFailure catch (error) {
      if (!mounted) return null;
      _message = _failure(error.problem);
      if (error.problem == QueryProblem.videoUnavailable &&
          link.videoId != null) {
        try {
          final stored = await catalog.saveMetadata(
            CatalogResult([
              (
                position: 1,
                video: VideoMetadata(
                  id: link.videoId,
                  availability: Availability.unavailable,
                ),
              ),
            ]),
          );
          await workspace.updateVideo(stored.items.single.video);
          if (mounted) await _refresh();
        } catch (_) {
          // A mensagem da consulta permanece visível.
        }
      }
    } catch (_) {
      if (mounted) {
        _message =
            'Não foi possível concluir a consulta. Verifique o diagnóstico em Configurações.';
      }
    } finally {
      if (mounted) {
        setState(() {
          _query = null;
          _busy = false;
        });
      }
    }
    return null;
  }

  Future<void> _details(WorkspaceRow row) async {
    if (_busy || _query != null || row.video.id == null) return;
    final result = await _retrieve(
      YoutubeLink.parse('https://www.youtube.com/watch?v=${row.video.id}'),
      QueryKind.video,
      append: false,
    );
    if (!mounted || result == null) return;
    final snapshot = ref.read(workspaceProvider).value;
    final updated = snapshot?.rows
        .where((item) => item.id == row.id)
        .firstOrNull;
    if (updated != null) await _output(snapshot!, updated);
  }

  Future<void> _output(WorkspaceSnapshot snapshot, WorkspaceRow? row) async {
    final current = snapshot.settings;
    final options = await showDialog<(OutputOptions?,)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(row == null ? 'Opções globais de saída' : 'Opções do item'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: OutputEditor(
              options: row?.output ?? current.output,
              videos: row == null
                  ? snapshot.rows.map((item) => item.video).toList()
                  : [row.video],
              onApply: (options) => Navigator.pop(context, (options,)),
              onReset: row?.output == null
                  ? null
                  : () => Navigator.pop(context, (null,)),
            ),
          ),
        ),
      ),
    );
    if (!mounted || options == null) return;
    if (row == null) {
      await _change(
        (store) => store.saveSettings((
          output: options.$1!,
          destination: current.destination,
          keepOriginal: current.keepOriginal,
        )),
      );
    } else {
      await _edit(row, output: (options.$1,));
    }
  }

  Future<void> _edit(
    WorkspaceRow row, {
    (OutputOptions?,)? output,
    (String?,)? destination,
    (PathDecision?,)? decision,
    bool? reuse,
  }) => _change(
    (store) => store.edit(
      row.id,
      output: output == null ? row.output : output.$1,
      destination: destination == null ? row.destination : destination.$1,
      decision: decision == null ? row.decision : decision.$1,
      reuse: reuse ?? row.reuse,
    ),
  );

  Future<void> _destination(
    WorkspaceSnapshot snapshot, {
    WorkspaceRow? row,
    bool playlist = false,
  }) async {
    final current = snapshot.settings;
    final folder = playlist ? snapshot.folders[row?.playlistId] : null;
    final defaultRoot =
        ref.read(defaultCatalogDestinationProvider).value?.value ?? '';
    final result = await showDialog<WorkspaceFolderEdit>(
      context: context,
      builder: (context) => WorkspaceDestinationDialog(
        playlist: playlist,
        global: row == null,
        destination: row == null
            ? (current.destination.isEmpty ? defaultRoot : current.destination)
            : playlist
            ? folder?.destination ?? ''
            : row.destination ?? '',
        folder: folder?.name ?? '',
        playlistTitle: row?.playlistTitle,
        decision: folder?.decision ?? ConflictChoice.none,
        keep: current.keepOriginal,
      ),
    );
    if (!mounted || result == null) return;
    if (row == null) {
      await _change(
        (store) => store.saveSettings((
          destination: result.destination,
          output: current.output,
          keepOriginal: result.keep,
        )),
      );
    } else if (playlist) {
      await _change(
        (store) => store.saveFolder(row.playlistId!, (
          destination: _nonempty(result.destination),
          name: _nonempty(result.folder),
          decision: result.decision,
        )),
      );
    } else {
      await _edit(row, destination: (_nonempty(result.destination),));
    }
  }

  Future<void> _decision(WorkspaceRow row, PlannedItem? plan) async {
    final decision = await showPathDecision(context, row.decision, plan);
    if (!mounted || decision == null) return;
    await _edit(
      row,
      decision: (decision.choice == ConflictChoice.none ? null : decision,),
    );
  }

  Future<void> _inspect(
    WorkspaceSnapshot snapshot,
    List<ExecutionTask> legacy, {
    bool all = false,
    bool onlyNew = false,
    bool legacyOnly = false,
  }) async {
    if (_busy || (!all && ref.read(executionControllerProvider).active)) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final planner = ref.read(downloadPlannerProvider);
      final defaultPath =
          ref.read(defaultCatalogDestinationProvider).value?.value ?? '';
      final requests = legacyOnly
          ? const <PlanningRequest>[]
          : snapshot.requests(defaultDestination: defaultPath, all: all);
      final groups = await planner.previewBatch(requests, all: all);
      if (!mounted) return;
      final plans = groups.expand((group) => group.plans).toList();
      setState(
        () => _plans
          ..clear()
          ..addEntries(plans.map((plan) => MapEntry(plan.item.position, plan))),
      );
      if (onlyNew) {
        await ref.read(workspaceRepositoryProvider).select({
          for (final plan in plans)
            if (plan.state == PlanState.fresh) plan.item.position,
        });
        if (!mounted) return;
        _markedJobs.clear();
        await _refresh();
      }
      if (!mounted || all) return;
      if (plans.isEmpty && legacy.isEmpty) {
        _message = 'Selecione os itens que deseja iniciar.';
        return;
      }
      setState(() => _showingPreview = true);
      final selected = await showDialog<bool>(
        context: context,
        builder: (context) =>
            WorkspacePreview(snapshot: snapshot, plans: plans, legacy: legacy),
      );
      if (!mounted || selected != true) return;
      setState(() => _showingPreview = false);
      final controller = ref.read(executionControllerProvider.notifier);
      final ids = <int>[for (final task in legacy) task.id];
      if (groups.isNotEmpty) {
        final registered = await planner.confirmBatch(groups);
        ids.addAll(registered.jobs.values);
        if (mounted) {
          _message =
              '${registered.summary.added} adicionados · '
              '${registered.summary.ignored} ignorados · ${registered.summary.blocked} bloqueados.';
        }
      }
      if (ids.isNotEmpty) {
        unawaited(
          controller.start(ids, keepOriginal: snapshot.settings.keepOriginal),
        );
      }
      if (!mounted) return;
      _markedJobs.removeAll(ids);
      ref.invalidate(executionTasksProvider);
      ref.invalidate(queuedPlansProvider);
      await _refresh();
    } on FormatException catch (error) {
      if (mounted) _message = error.message;
    } catch (_) {
      if (mounted) {
        _message =
            'Não foi possível verificar ou registrar as tarefas. Consulte o diagnóstico.';
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _showingPreview = false;
        });
      }
    }
  }

  Future<void> _retry(WorkspaceSnapshot snapshot, ExecutionTask task) async {
    final ok = await workspaceConfirm(
      context,
      title: 'Converter novamente?',
      message:
          'O MediaFlow verificará as origens preservadas e abrirá uma nova tentativa de conversão.',
      label: 'Converter',
    );
    if (!mounted ||
        !ok ||
        task.retryAttempt == null ||
        task.requiresReconciliation) {
      return;
    }
    unawaited(
      ref
          .read(executionControllerProvider.notifier)
          .start(
            [task.id],
            keepOriginal: snapshot.settings.keepOriginal,
            retryAttempt: task.retryAttempt,
          ),
    );
  }

  Future<void> _clear() async {
    final ok = await workspaceConfirm(
      context,
      title: 'Limpar lista de trabalho?',
      message:
          'Arquivos, tarefas e histórico serão mantidos. Itens ativos, autorizados ou com publicação pendente permanecerão na lista.',
      label: 'Limpar lista',
    );
    if (!mounted || !ok) return;
    _markedJobs.clear();
    await _remove();
  }

  Future<void> _remove({int? row, int? job}) {
    final authorized = ref.read(executionControllerProvider).authorized;
    return _change(
      (store) => store.remove(rowId: row, jobId: job, authorized: authorized),
    );
  }

  Future<void> _select(Set<int> ids) =>
      _change((store) => store.select(ids), resetPreview: false);

  bool _protected(ExecutionTask? task, bool authorized) =>
      task != null &&
      (authorized ||
          task.runnable ||
          task.stage.running ||
          task.stage == ExecutionStage.interrupted ||
          task.requiresReconciliation);

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(workspaceProvider);
    final tasks = ref.watch(executionTasksProvider);
    final run = ref.watch(executionControllerProvider);
    ref.watch(defaultCatalogDestinationProvider);
    final snapshot = state.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _link,
                enabled: _query == null && !_busy,
                decoration: const InputDecoration(
                  labelText: 'Link do YouTube',
                  hintText: 'Cole o link de um vídeo ou playlist',
                  isDense: true,
                ),
                onSubmitted: (_) => _consult(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: _query == null && !_busy && snapshot != null
                  ? _consult
                  : null,
              icon: const Icon(Icons.search),
              label: const Text('Consultar'),
            ),
            if (_query != null)
              IconButton(
                tooltip: 'Cancelar consulta',
                onPressed: _query!.cancel,
                icon: const Icon(Icons.close),
              ),
          ],
        ),
        if (_query != null || (_busy && !_showingPreview))
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: LinearProgressIndicator(),
          ),
        if (_message != null || run.message != null)
          Semantics(
            liveRegion: true,
            child: Text(
              [?_message, ?run.message].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        Expanded(
          child: snapshot != null
              ? _workspace(
                  snapshot,
                  tasks.value ?? const [],
                  run,
                  tasks.hasError,
                )
              : Center(
                  child: state.hasError
                      ? OutlinedButton(
                          onPressed: () => ref.invalidate(workspaceProvider),
                          child: const Text(
                            'Tentar abrir a lista de trabalho novamente',
                          ),
                        )
                      : const CircularProgressIndicator(),
                ),
        ),
      ],
    );
  }

  Widget _workspace(
    WorkspaceSnapshot snapshot,
    List<ExecutionTask> tasks,
    ExecutionView run,
    bool taskError,
  ) {
    final byId = {for (final task in tasks) task.id: task};
    final linked = snapshot.rows.map((row) => row.jobId).nonNulls.toSet();
    final visible = tasks
        .where((task) => !snapshot.hiddenJobs.contains(task.id))
        .toList();
    final legacy = visible.where((task) => !linked.contains(task.id)).toList();
    final selectedLegacy = visible
        .where((task) => task.runnable && _markedJobs.contains(task.id))
        .toList();
    final selected = {
      for (final row in snapshot.rows)
        if (row.selected) row.id,
    };
    final candidates = {
      for (final row in snapshot.rows)
        if (row.jobId == null &&
            selectable((position: row.position, video: row.video)))
          row.id,
    };
    final needle = _search.trim().toLowerCase();
    bool matches(List<String?> sources) =>
        needle.isEmpty ||
        sources.nonNulls.any((value) => value.toLowerCase().contains(needle));
    final shown = snapshot.rows
        .where(
          (row) => matches([
            row.video.title,
            row.video.channel,
            row.playlistTitle,
            row.video.id,
          ]),
        )
        .toList();
    final shownLegacy = legacy
        .where((row) => matches([row.title, row.plannedPath]))
        .toList();
    final duration = snapshot.rows
        .where((row) => row.selected)
        .map((row) => row.video.durationMs ?? 0)
        .fold(0, (total, value) => total + value);
    final playing = run.progress;
    ExecutionStage visibleStage(ExecutionTask task) =>
        playing?.jobId == task.id ? playing!.stage : task.stage;

    final controls = <Widget>[
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextField(
              decoration: const InputDecoration(
                labelText: 'Pesquisar por título ou canal',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
              onChanged: (value) => setState(() => _search = value),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Controles de seleção',
            enabled:
                !_busy && (candidates.isNotEmpty || selectedLegacy.isNotEmpty),
            icon: const Icon(Icons.checklist),
            onSelected: (value) {
              switch (value) {
                case 'all':
                  _select(candidates);
                case 'none':
                  setState(_markedJobs.clear);
                  _select({});
                case 'invert':
                  _select(candidates.difference(selected));
                case 'new':
                  _inspect(snapshot, const [], all: true, onlyNew: true);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'all', child: Text('Marcar todos')),
              PopupMenuItem(value: 'none', child: Text('Desmarcar todos')),
              PopupMenuItem(value: 'invert', child: Text('Inverter seleção')),
              PopupMenuItem(
                value: 'new',
                child: Text('Selecionar somente novos'),
              ),
            ],
          ),
        ],
      ),
      Wrap(
        spacing: 8,
        runSpacing: 2,
        children: [
          FilledButton.icon(
            onPressed:
                _busy ||
                    run.active ||
                    (selected.isEmpty && selectedLegacy.isEmpty)
                ? null
                : () => _inspect(snapshot, selectedLegacy),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Iniciar download'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _output(snapshot, null),
            child: const Text('Opções globais'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _destination(snapshot),
            child: const Text('Destino'),
          ),
          TextButton(
            onPressed: !_busy && candidates.isNotEmpty
                ? () => _inspect(snapshot, const [], all: true)
                : null,
            child: const Text('Verificar duplicidade'),
          ),
          TextButton(
            onPressed: !_busy && (snapshot.rows.isNotEmpty || legacy.isNotEmpty)
                ? _clear
                : null,
            child: const Text('Limpar lista'),
          ),
        ],
      ),
      Text(
        [
          '${snapshot.rows.length + legacy.length} itens',
          '${selected.length + selectedLegacy.length} selecionados',
          if (duration > 0) '${_duration(duration)} de duração conhecida',
          '${visible.where((task) => visibleStage(task) == ExecutionStage.waiting).length} aguardando',
          '${visible.where((task) => visibleStage(task).running).length} executando',
          '${visible.where((task) => visibleStage(task) == ExecutionStage.done).length} concluídos',
          '${visible.where((task) => {ExecutionStage.failed, ExecutionStage.blocked}.contains(visibleStage(task))).length} com falhas ou bloqueios',
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      if (run.active) ...[
        Row(
          children: [
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  playing == null
                      ? 'Preparando execução…'
                      : '${byId[playing.jobId]?.title ?? "Tarefa em execução"} · ${playing.stage.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            TextButton(
              onPressed: playing?.stage == ExecutionStage.publishing
                  ? null
                  : ref.read(executionControllerProvider.notifier).cancel,
              child: const Text('Cancelar lote'),
            ),
          ],
        ),
        LinearProgressIndicator(value: playing?.fraction),
      ],
      if (taskError)
        const Text('Não foi possível consultar as tarefas registradas.'),
      const SizedBox(height: 8),
    ];
    final itemCount = shown.length + shownLegacy.length;
    Widget item(BuildContext context, int index) {
      if (index >= shown.length) {
        return _legacy(snapshot, shownLegacy[index - shown.length], run);
      }
      final row = shown[index];
      return _tile(snapshot, row, byId[row.jobId], run, selected);
    }

    final empty = Text(
      snapshot.rows.isEmpty && legacy.isEmpty
          ? 'A lista de trabalho está vazia.'
          : 'Nenhum item corresponde à pesquisa.',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxHeight < 300 ||
            MediaQuery.textScalerOf(context).scale(16) >= 24 &&
                constraints.maxHeight < 460;
        if (compact) {
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: controls,
                ),
              ),
              if (itemCount == 0)
                SliverToBoxAdapter(child: empty)
              else
                SliverList.builder(itemCount: itemCount, itemBuilder: item),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...controls,
            Expanded(
              child: itemCount == 0
                  ? Align(alignment: Alignment.topLeft, child: empty)
                  : ListView.builder(itemCount: itemCount, itemBuilder: item),
            ),
          ],
        );
      },
    );
  }

  Widget _taskInfo(
    WorkspaceSnapshot snapshot,
    ExecutionTask? task,
    ExecutionView run, {
    int? jobId,
  }) {
    final id = task?.id ?? jobId;
    final progress = run.progress?.jobId == id ? run.progress : null;
    return ExecutionDetails(
      task: task,
      progress: progress,
      authorized: run.authorized.contains(id),
      cancel:
          progress != null &&
              run.active &&
              progress.stage != ExecutionStage.publishing
          ? ref.read(executionControllerProvider.notifier).cancel
          : null,
      retry:
          task != null &&
              !run.active &&
              task.retryAttempt != null &&
              !task.requiresReconciliation
          ? () => _retry(snapshot, task)
          : null,
    );
  }

  Widget _legacy(
    WorkspaceSnapshot snapshot,
    ExecutionTask task,
    ExecutionView run,
  ) => Card(
    key: ValueKey('job-${task.id}'),
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(task.title),
            subtitle: const Text('Tarefa registrada'),
            value: task.runnable && _markedJobs.contains(task.id),
            onChanged: _busy || run.active || !task.runnable
                ? null
                : (value) => setState(() {
                    if (value == true) {
                      _markedJobs.add(task.id);
                    } else {
                      _markedJobs.remove(task.id);
                    }
                  }),
          ),
          _taskInfo(snapshot, task, run),
          Wrap(
            spacing: 8,
            children: [
              if (task.runnable)
                TextButton(
                  onPressed: _busy || run.active
                      ? null
                      : () => _inspect(snapshot, [task], legacyOnly: true),
                  child: const Text('Iniciar tarefa'),
                ),
              if (!_protected(task, run.authorized.contains(task.id)))
                TextButton(
                  onPressed: _busy ? null : () => _remove(job: task.id),
                  child: const Text('Remover da lista'),
                ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _tile(
    WorkspaceSnapshot snapshot,
    WorkspaceRow row,
    ExecutionTask? task,
    ExecutionView run,
    Set<int> selection,
  ) {
    final video = row.video;
    final plan = _plans[row.id];
    final options = row.output ?? snapshot.settings.output;
    final authorized = run.authorized.contains(row.jobId);
    final editable = row.jobId == null;
    final canSelect =
        editable && selectable((position: row.position, video: video));
    final resolution = options.resolutionFor(video);
    final playlist = row.playlistId;
    final folder = snapshot.folders[playlist];
    final destination = row.destination ?? folder?.destination;
    return Card(
      key: ValueKey(row.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: editable
                  ? row.selected
                  : task?.runnable == true && _markedJobs.contains(task?.id),
              onChanged: _busy
                  ? null
                  : canSelect
                  ? (value) {
                      final selected = selection.toSet();
                      if (value == true) {
                        selected.add(row.id);
                      } else {
                        selected.remove(row.id);
                      }
                      _select(selected);
                    }
                  : task?.runnable == true && !run.active
                  ? (value) => setState(() {
                      if (value == true) {
                        _markedJobs.add(task!.id);
                      } else {
                        _markedJobs.remove(task!.id);
                      }
                    })
                  : null,
              title: Text(
                '${playlist == null ? "" : "${row.position}. "}${video.title ?? "Título desconhecido"}',
              ),
              subtitle: Text(
                [
                  video.channel ?? 'Canal desconhecido',
                  if (playlist != null) row.playlistTitle ?? playlist,
                  video.durationMs == null
                      ? 'Duração desconhecida'
                      : _duration(video.durationMs!),
                  switch (video.availability) {
                    Availability.available => 'Disponível',
                    Availability.unavailable => 'Indisponível',
                    Availability.unknown =>
                      'Disponibilidade ainda não verificada',
                  },
                  if (editable)
                    plan?.state.label ?? 'Duplicidade ainda não verificada',
                  if (editable) _profile(options.profile),
                  if (editable && resolution != null)
                    '${resolution}p disponíveis',
                  if (editable && row.output != null) 'Opções individuais',
                  if (editable && destination != null) destination,
                  if (editable && folder?.name != null) folder!.name!,
                  if (editable) ...[?plan?.notice, ?plan?.file?.value],
                  if (editable && plan?.reusable != null)
                    'Origem para reaproveitar: ${plan!.reusable!.value}',
                ].join(' · '),
              ),
              secondary: video.thumbnail == null
                  ? null
                  : Image.network(
                      video.thumbnail.toString(),
                      width: 64,
                      height: 38,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.image_not_supported_outlined),
                    ),
            ),
            if (!editable) _taskInfo(snapshot, task, run, jobId: row.jobId),
            Wrap(
              spacing: 6,
              children: [
                if (canSelect) ...[
                  TextButton(
                    onPressed: _busy ? null : () => _output(snapshot, row),
                    child: const Text('Opções do item'),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _destination(snapshot, row: row),
                    child: const Text('Destino do item'),
                  ),
                  if (playlist != null)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => _destination(
                              snapshot,
                              row: row,
                              playlist: true,
                            ),
                      child: const Text('Pasta da playlist'),
                    ),
                  TextButton(
                    onPressed: !_busy && _query == null
                        ? () => _details(row)
                        : null,
                    child: const Text('Consultar detalhes'),
                  ),
                  if (plan?.state == PlanState.conflict ||
                      plan?.state == PlanState.unknown ||
                      plan?.state == PlanState.pathIssue ||
                      row.decision != null)
                    TextButton(
                      onPressed: _busy ? null : () => _decision(row, plan),
                      child: const Text('Tratar conflito'),
                    ),
                  if (plan?.reusable != null || row.reuse)
                    FilterChip(
                      label: const Text('Autorizar reaproveitamento'),
                      selected: row.reuse,
                      onSelected: _busy
                          ? null
                          : (value) => _edit(row, reuse: value),
                    ),
                ],
                if (!editable && task?.runnable == true)
                  TextButton(
                    onPressed: _busy || run.active
                        ? null
                        : () => _inspect(snapshot, [task!], legacyOnly: true),
                    child: const Text('Iniciar tarefa'),
                  ),
                if (video.id != null &&
                    video.availability != Availability.unavailable)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _change((store) => store.duplicate(row.id)),
                    child: const Text('Outra saída'),
                  ),
                if ((editable || task != null) && !_protected(task, authorized))
                  TextButton(
                    onPressed: _busy ? null : () => _remove(row: row.id),
                    child: const Text('Remover da lista'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String? _nonempty(String value) => value.isEmpty ? null : value;

String _duration(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String _profile(OutputProfile profile) => switch (profile.quality) {
  VideoQuality.original => 'MP4 · Original',
  VideoQuality.high => 'MP4 · Alta',
  VideoQuality.medium => 'MP4 · Média',
  VideoQuality.low => 'MP4 · Baixa',
  null => 'MP3 · ${profile.bitrate} kbps',
};

String _failure(QueryProblem problem) => switch (problem) {
  QueryProblem.missingEngine =>
    'yt-dlp não está configurado. Abra Configurações para indicar o executável.',
  QueryProblem.start => 'O yt-dlp não pôde ser iniciado.',
  QueryProblem.timeout => 'A consulta excedeu o tempo limite.',
  QueryProblem.cancelled => 'Consulta cancelada.',
  QueryProblem.videoUnavailable => 'O vídeo está indisponível.',
  QueryProblem.playlistUnavailable => 'A playlist está indisponível.',
  QueryProblem.network => 'Falha de rede durante a consulta.',
  QueryProblem.rateLimit =>
    'O YouTube limitou as solicitações (HTTP 429). Aguarde antes de consultar novamente.',
  QueryProblem.authentication =>
    'O YouTube exige autenticação para esta consulta.',
  QueryProblem.robot => 'O YouTube exige verificação humana.',
  QueryProblem.invalidJson => 'O motor retornou metadados em formato inválido.',
  QueryProblem.incomplete => 'O motor retornou metadados incompletos.',
  QueryProblem.limit =>
    'A resposta excedeu o limite da consulta. Os resultados parciais foram descartados.',
  QueryProblem.engine => 'O yt-dlp não concluiu a consulta.',
};
