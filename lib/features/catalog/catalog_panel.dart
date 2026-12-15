import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/desktop_preferences.dart';
import '../../core/desktop_session.dart';
import '../../data/sqlite/sqlite_workspace_repository.dart';
import '../../domain/catalog/link_review.dart';
import '../../domain/infrastructure/access_configuration.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/workspace.dart';
import '../../domain/catalog/youtube_link.dart';
import '../../domain/execution/execution.dart';
import '../../domain/execution/authorized_queue.dart';
import '../../services/execution/batch_scheduler.dart';
import '../../domain/persistence/job_repository.dart';
import '../../services/catalog/youtube_metadata_service.dart';
import '../../services/process/process_runner.dart';
import '../downloads/execution_controller.dart';
import '../downloads/subtitle_dialog.dart';
import '../downloads/execution_details.dart';
import 'catalog_providers.dart';
import 'catalog_thumbnail.dart';
import 'link_review_dialog.dart';
import 'workspace_dialogs.dart';
import 'output_editor.dart';

final _providerPause = Provider.autoDispose.family<bool, DateTime>((
  ref,
  deadline,
) {
  final remaining = deadline.difference(DateTime.now());
  if (remaining <= Duration.zero) return false;
  final timer = Timer(remaining, ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return true;
});

class CatalogPanel extends ConsumerStatefulWidget {
  const CatalogPanel({super.key, this.linkFocus, this.searchFocus});

  final FocusNode? linkFocus;
  final FocusNode? searchFocus;
  @override
  ConsumerState<CatalogPanel> createState() => _CatalogPanelState();
}

class _CatalogPanelState extends ConsumerState<CatalogPanel> {
  final _link = TextEditingController();
  final _searchInput = TextEditingController();
  final _markedJobs = <int>{};
  final _plans = <int, PlannedItem>{};
  final _expandedGroups = <String?>{};
  var _search = '';
  var _busy = false;
  var _resolvingConflicts = false;
  var _startRevision = 0;
  String? _message;
  ProcessCancellation? _query;

  @override
  void dispose() {
    _query?.cancel();
    _link.dispose();
    _searchInput.dispose();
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
    if (_query != null || _busy || ref.read(workspaceProvider).value == null) {
      return;
    }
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
  }) => _retrieveQueries([(link: link, kind: kind)], append: append);

  Future<void> _consultMultiple([String initialText = '']) async {
    if (_query != null || _busy) return;
    final queries = await showDialog<List<LinkQuery>>(
      context: context,
      builder: (_) => LinkReviewDialog(initialText: initialText),
    );
    if (!mounted || queries == null || _query != null || _busy) return;
    await _retrieveQueries(queries, append: true, multiple: true);
  }

  Future<void> _useClipboard(List<String> links) async {
    if (_query != null || _busy) return;
    ref.read(clipboardSuggestionProvider.notifier).clear();
    if (_link.text.trim().isEmpty && links.length == 1) {
      _link.text = links.single;
      widget.linkFocus?.requestFocus();
      return;
    }
    await _consultMultiple(
      [if (_link.text.trim().isNotEmpty) _link.text, ...links].join('\n'),
    );
  }

  Future<CatalogResult?> _retrieveQueries(
    List<LinkQuery> queries, {
    required bool append,
    bool multiple = false,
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
      final controller = ref.read(executionControllerProvider.notifier);
      final session = service is YoutubeMetadataService
          ? await service.access?.session()
          : null;
      var completed = 0;
      var failures = 0;
      String? failureMessage;
      CatalogResult? last;
      for (final (:link, :kind) in queries) {
        try {
          Future<CatalogResult> request() async {
            if (cancellation.isCancelled || !mounted) {
              throw const QueryFailure(QueryProblem.cancelled);
            }
            if (service is YoutubeMetadataService) {
              return service.queryWithAccess(
                link,
                kind,
                cancellation,
                session: session,
              );
            }
            return service.query(link, kind, cancellation);
          }

          final metadata = multiple || session?.authenticated == true
              ? await controller.prepareDispatch(request)
              : await request();
          if (cancellation.isCancelled || !mounted) {
            throw const QueryFailure(QueryProblem.cancelled);
          }
          final result = await catalog.saveMetadata(metadata);
          if (append) {
            final count = await workspace.append(result);
            if (mounted && !multiple) {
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
          completed++;
          last = result;
          if (mounted) {
            await _refresh();
            if (mounted) _plans.clear();
          }
        } on QueryFailure catch (error) {
          if (!mounted) return null;
          failures++;
          failureMessage = _failure(error.problem);
          if (error.problem == QueryProblem.videoUnavailable &&
              link.videoId != null &&
              kind == QueryKind.video) {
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
          if (error.problem.stopsPlanning) break;
        } on ExecutionFailure catch (error) {
          failures++;
          failureMessage = error.issue.label;
          break;
        }
      }
      if (mounted && multiple) {
        _message = [
          _count(completed, 'consulta concluída', 'consultas concluídas'),
          if (failures > 0) _count(failures, 'falha'),
          ?failureMessage,
        ].join(' · ');
      } else if (mounted && failureMessage != null) {
        _message = failureMessage;
      }
      return last;
    } on AccessFailure catch (error) {
      if (mounted) _message = error.problem.label;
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

  Future<void> _output(
    WorkspaceSnapshot snapshot,
    WorkspaceRow? row, {
    String? playlist,
  }) async {
    final current = snapshot.settings;
    final group = playlist ?? row?.playlistId;
    final override = row != null
        ? row.output
        : snapshot.playlistOutputs[playlist];
    final options = await showDialog<(OutputOptions?,)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          row != null
              ? 'Opções do item'
              : playlist != null
              ? 'Opções da playlist'
              : 'Opções globais de saída',
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: OutputEditor(
              options:
                  override ?? snapshot.playlistOutputs[group] ?? current.output,
              videos: row == null
                  ? snapshot.rows
                        .where(
                          (item) =>
                              playlist == null || item.playlistId == playlist,
                        )
                        .map((item) => item.video)
                        .toList()
                  : [row.video],
              onApply: (options) => Navigator.pop(context, (options,)),
              onReset: override == null
                  ? null
                  : () => Navigator.pop(context, (null,)),
            ),
          ),
        ),
      ),
    );
    if (!mounted || options == null) return;
    if (playlist != null) {
      await _change((store) => store.savePlaylistOutput(playlist, options.$1));
    } else if (row == null) {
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
    String? playlistId,
    String? playlistTitle,
  }) async {
    final playlist = playlistId != null;
    final current = snapshot.settings;
    final folder = playlist ? snapshot.folders[playlistId] : null;
    final defaultRoot =
        ref.read(defaultCatalogDestinationProvider).value?.value ?? '';
    final result = await showDialog<WorkspaceFolderEdit>(
      context: context,
      builder: (context) => WorkspaceDestinationDialog(
        playlist: playlist,
        global: row == null && !playlist,
        destination: playlist
            ? folder?.destination ?? ''
            : row != null
            ? row.destination ?? ''
            : current.destination.isEmpty
            ? defaultRoot
            : current.destination,
        folder: folder?.name ?? '',
        playlistTitle: playlistTitle,
        decision: folder?.decision ?? ConflictChoice.none,
        keep: current.keepOriginal,
      ),
    );
    if (!mounted || result == null) return;
    if (row == null && !playlist) {
      await _change(
        (store) => store.saveSettings((
          destination: result.destination,
          output: current.output,
          keepOriginal: result.keep,
        )),
      );
    } else if (playlist) {
      await _change(
        (store) => store.saveFolder(playlistId, (
          destination: _nonempty(result.destination),
          name: _nonempty(result.folder),
          decision: result.decision,
        )),
      );
    } else {
      await _edit(row!, destination: (_nonempty(result.destination),));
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
    WorkspaceSnapshot snapshot, {
    Set<int> rows = const {},
    Set<int> jobs = const {},
    bool verifyAll = false,
    bool onlyNew = false,
  }) async {
    if (_busy ||
        (!verifyAll &&
            !onlyNew &&
            ref.read(executionControllerProvider).active)) {
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final formatFailures = <QueryProblem>[];
      final metadataService = ref.read(metadataServiceProvider);
      final session =
          verifyAll || onlyNew || metadataService is! YoutubeMetadataService
          ? null
          : await metadataService.access?.session();
      if (!mounted) return;
      final workspaceStore = ref.read(workspaceRepositoryProvider);
      if (workspaceStore is SqliteWorkspaceRepository) {
        final ids = {
          for (final row in snapshot.rows)
            if (verifyAll ||
                onlyNew ||
                rows.contains(row.id) ||
                row.jobId != null)
              ?row.video.id,
        };
        final sync = await ref
            .read(mediaMaintenanceProvider)
            .synchronize(videoIds: ids);
        if (!mounted) return;
        if (sync.removed > 0) {
          snapshot = await workspaceStore.load();
          if (!mounted) return;
          if (onlyNew) {
            rows = {
              for (final row in snapshot.rows)
                if (selectableWorkspaceRow(row)) row.id,
            };
          }
          await _refresh();
          if (!mounted) return;
        }
      }
      if (!verifyAll && !onlyNew) {
        final incomplete = {
          for (final row in snapshot.rows)
            if (rows.contains(row.id) &&
                row.video.native == null &&
                row.video.id != null &&
                snapshot.outputFor(row).profile.format == 'original')
              row.video.id!,
        };
        if (incomplete.isNotEmpty) {
          final cancellation = ProcessCancellation();
          setState(() => _query = cancellation);
          final service = ref.read(metadataServiceProvider);
          final execution = ref.read(executionControllerProvider.notifier);
          final catalog = ref.read(catalogRepositoryProvider);
          final workspace = ref.read(workspaceRepositoryProvider);
          final rejected = <String>{};
          for (final (index, id) in incomplete.indexed) {
            setState(
              () => _message =
                  'Consultando formatos: ${index + 1} de ${incomplete.length} vídeos',
            );
            try {
              final result = await execution.prepareDispatch(() {
                final target = YoutubeLink.parse(
                  'https://www.youtube.com/watch?v=$id',
                );
                return service is YoutubeMetadataService
                    ? service.queryWithAccess(
                        target,
                        QueryKind.video,
                        cancellation,
                        session: session,
                      )
                    : service.query(target, QueryKind.video, cancellation);
              });
              if (cancellation.isCancelled || !mounted) return;
              final resultStored = await catalog.saveMetadata(result);
              await workspace.updateVideo(resultStored.items.single.video);
            } on QueryFailure catch (error) {
              if (!mounted || cancellation.isCancelled) return;
              if (error.problem.stopsPlanning) {
                await _refresh();
                if (mounted) {
                  _message =
                      '${_failure(error.problem)} Seleção preservada para nova verificação.';
                }
                return;
              }
              rejected.add(id);
              formatFailures.add(error.problem);
              if (error.problem == QueryProblem.videoUnavailable) {
                final stored = await catalog.saveMetadata(
                  CatalogResult([
                    (
                      position: 1,
                      video: VideoMetadata(
                        id: id,
                        availability: Availability.unavailable,
                      ),
                    ),
                  ]),
                );
                await workspace.updateVideo(stored.items.single.video);
              }
            }
            if (!mounted || cancellation.isCancelled) return;
          }
          if (rejected.isNotEmpty) {
            rows = {
              for (final row in snapshot.rows)
                if (rows.contains(row.id) && !rejected.contains(row.video.id))
                  row.id,
            };
          }
          if (!mounted) return;
          snapshot = await workspace.load();
          if (!mounted) return;
          _query = null;
          await _refresh();
          if (!mounted) return;
        }
      }
      final planner = ref.read(downloadPlannerProvider);
      final defaultPath =
          ref.read(defaultCatalogDestinationProvider).value?.value ?? '';
      final invalid = <int, String>{};
      List<PlanningRequest> requests({
        Map<int, PathDecision> decisions = const {},
        Map<int, ReplacementApproval> replacements = const {},
      }) => snapshot.requests(
        defaultDestination: defaultPath,
        all: verifyAll,
        selectedIds: rows,
        decisions: decisions,
        replacements: replacements,
        onInvalidDestination: (id, notice) => invalid[id] = notice,
      );

      var groups = await planner.previewBatch(
        requests(),
        all: verifyAll,
        observeReplacements: !verifyAll && !onlyNew,
      );
      if (!mounted) return;
      final plans = groups.expand((group) => group.plans).toList();
      _showPlans(plans);
      if (invalid.isNotEmpty) {
        _message =
            '${invalid.length} com destino inválido. ${invalid.values.first}';
      }
      if (onlyNew) {
        await ref.read(workspaceRepositoryProvider).select({
          for (final plan in plans)
            if (plan.state == PlanState.fresh ||
                plan.state == PlanState.missing)
              plan.item.position,
        });
        if (!mounted) return;
        _markedJobs.clear();
        await _refresh();
        return;
      }
      if (verifyAll) return;

      final conflicts = plans
          .where((plan) => plan.state == PlanState.conflict)
          .toList();
      if (conflicts.isNotEmpty) {
        setState(() => _resolvingConflicts = true);
        final choices = await resolveWorkspaceConflicts(
          context,
          conflicts,
          eligible:
              jobs.isNotEmpty || plans.any((plan) => registrable(plan.state)),
        );
        if (!mounted || choices == null) return;
        setState(() => _resolvingConflicts = false);
        if (choices.isNotEmpty) {
          final replacements = <int, ReplacementApproval>{
            for (final conflict in conflicts)
              if (choices[conflict.item.position]?.choice ==
                      ConflictChoice.replace &&
                  conflict.replacementStamp != null)
                conflict.item.position: (
                  file: conflict.file!.identity,
                  fileKey: conflict.fileKey!,
                  stamp: conflict.replacementStamp!,
                ),
          };
          groups = await planner.previewBatch(
            requests(decisions: choices, replacements: replacements),
          );
          if (!mounted) return;
          _showPlans(groups.expand((group) => group.plans));
          final store = ref.read(workspaceRepositoryProvider);
          for (final row in snapshot.rows) {
            final choice = choices[row.id];
            if (choice != null && choice.choice != ConflictChoice.replace) {
              await store.edit(
                row.id,
                output: row.output,
                destination: row.destination,
                decision: choice,
                reuse: row.reuse,
              );
            }
          }
          if (!mounted) return;
        }
      }

      final controller = ref.read(executionControllerProvider.notifier);
      final ids = jobs.toSet();
      final positions = <int, (String?, int)>{};
      for (final task
          in ref.read(executionTasksProvider).value ?? <ExecutionTask>[]) {
        if (ids.contains(task.id)) {
          positions[task.id] = (task.playlistId, task.position ?? task.id);
        }
      }
      final confirmed = await planner.confirmAndAuthorize(
        groups,
        existing: ids.toList(),
        keepOriginal: snapshot.settings.keepOriginal,
        accessRevision: session?.revision,
      );
      if (groups.isNotEmpty) {
        final registered = confirmed.registration;
        ids.addAll(registered.jobs.values);
        for (final row in snapshot.rows) {
          if (registered.jobs[row.id] case final id?) {
            positions[id] = (row.playlistId, row.position);
          }
        }
        if (mounted) {
          _message =
              '${registered.summary.added} adicionados · '
                      '${registered.summary.ignored} ignorados · ${registered.summary.blocked + invalid.length + formatFailures.length} bloqueados. '
                      '${formatFailures.isEmpty ? '' : '${_failure(formatFailures.first)} '}'
                      '${invalid.values.firstOrNull ?? plans.where((plan) => plan.state == PlanState.unavailable).map((plan) => plan.notice).nonNulls.firstOrNull ?? ''}'
                  .trimRight();
        }
      }
      if (confirmed.authorized case final batch?) {
        if (mounted) {
          unawaited(
            controller.start(
              batch.pending,
              keepOriginal: batch.keepOriginal,
              batchId: batch.id,
            ),
          );
        }
      } else if (ids.isNotEmpty) {
        final ordered = <int>[];
        final byPlaylist = <String?, List<int>>{};
        for (final id in ids) {
          (byPlaylist[positions[id]?.$1] ??= []).add(id);
        }
        for (final group in byPlaylist.values) {
          group.sort((a, b) {
            final order = (positions[a]?.$2 ?? a).compareTo(
              positions[b]?.$2 ?? b,
            );
            return order == 0 ? a.compareTo(b) : order;
          });
          ordered.addAll(group);
        }
        unawaited(
          controller.start(
            ordered,
            keepOriginal: snapshot.settings.keepOriginal,
          ),
        );
      } else if (mounted) {
        _message = ['Nenhum item foi iniciado.', ?_message].join(' ');
      }
      if (!mounted) return;
      _markedJobs.removeAll(ids);
      ref.invalidate(executionTasksProvider);
      ref.invalidate(queuedPlansProvider);
      await _refresh();
    } on ExecutionFailure catch (error) {
      if (mounted) _message = error.issue.label;
    } on AccessFailure catch (error) {
      if (mounted) _message = error.problem.label;
    } on QueryFailure catch (error) {
      if (mounted) _message = _failure(error.problem);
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
          _query = null;
          _resolvingConflicts = false;
        });
      }
    }
  }

  VoidCallback _startAction(
    WorkspaceSnapshot snapshot, {
    Set<int> rows = const {},
    Set<int> jobs = const {},
  }) {
    final revision = _startRevision;
    return () {
      if (_busy ||
          revision != _startRevision ||
          ref.read(executionControllerProvider).active) {
        return;
      }
      _startRevision++;
      unawaited(_inspect(snapshot, rows: rows, jobs: jobs));
    };
  }

  void _showPlans(Iterable<PlannedItem> plans) => setState(
    () => _plans
      ..clear()
      ..addEntries(plans.map((plan) => MapEntry(plan.item.position, plan))),
  );

  Future<void> _retry(WorkspaceSnapshot snapshot, ExecutionTask task) async {
    final native = task.profile.startsWith('Original');
    final ok = await workspaceConfirm(
      context,
      title: native ? 'Unificar novamente?' : 'Converter novamente?',
      message: native
          ? 'O MediaFlow verificará as origens preservadas e repetirá a unificação sem conversão.'
          : 'O MediaFlow verificará as origens preservadas e abrirá uma nova tentativa de conversão.',
      label: native ? 'Unificar' : 'Converter',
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
    await _remove();
  }

  Future<void> _remove({int? row, int? job, ({String? playlistId})? group}) {
    final authorized = ref.read(executionControllerProvider).authorized;
    final markedJob =
        job ??
        ref
            .read(workspaceProvider)
            .value
            ?.rows
            .where((item) => item.id == row)
            .firstOrNull
            ?.jobId;
    return _change((store) async {
      final result = await store.remove(
        rowId: row,
        jobId: job,
        group: group,
        authorized: authorized,
      );
      if (!mounted) return;
      if (row == null && job == null && group == null) {
        _markedJobs.clear();
        _search = '';
        _searchInput.clear();
        _link.clear();
      } else if (group != null && result.removed > 0) {
        _expandedGroups.remove(group.playlistId);
      } else if (markedJob != null && result.removed > 0) {
        _markedJobs.remove(markedJob);
      }
      _message =
          '${result.removed} removidos da lista · ${result.protected} protegidos.';
    });
  }

  Future<void> _select(_Selection previous, _Selection selection) async {
    if (_busy) return;
    void markJobs() => _markedJobs
      ..clear()
      ..addAll(selection.jobs);
    if (setEquals(previous.rows, selection.rows)) {
      setState(markJobs);
      return;
    }
    await _change((store) async {
      await store.select(selection.rows);
      if (mounted) markJobs();
    }, resetPreview: false);
  }

  void _mark(_Selection selection, int id, bool checked, {required bool job}) {
    final next = (rows: selection.rows.toSet(), jobs: selection.jobs.toSet());
    final changed = job ? next.jobs : next.rows;
    if (checked) {
      changed.add(id);
    } else {
      changed.remove(id);
    }
    _select(selection, next);
  }

  bool _eligible(ExecutionTask? task, ExecutionView run) =>
      task != null &&
      task.runnable &&
      task.stage == ExecutionStage.waiting &&
      !task.requiresReconciliation &&
      !run.authorized.contains(task.id);

  bool _protected(ExecutionTask? task, ExecutionView run) =>
      task != null &&
      (run.authorized.contains(task.id) ||
          task.stage.running ||
          task.stage == ExecutionStage.paused ||
          task.requiresReconciliation);

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(workspaceProvider);
    final tasks = ref.watch(executionTasksProvider);
    final execution = ref.watch(executionControllerProvider);
    final batches =
        ref.watch(pendingBatchesProvider).value ?? const <AuthorizedBatch>[];
    final run = (
      active: execution.active,
      progress: execution.progress,
      progressByJob: execution.progressByJob,
      transition: execution.transition,
      batchId: execution.batchId,
      message: execution.message,
      authorized: {
        ...execution.authorized,
        for (final batch in batches) ...batch.pending,
      },
    );
    final groups = ref.watch(queueGroupsProvider).value ?? const <QueueGroup>[];
    final current = ref
        .watch(
          queueOverviewProvider(
            run.active ? run.batchId : batches.firstOrNull?.id ?? run.batchId,
          ),
        )
        .value;
    ref.watch(defaultCatalogDestinationProvider);
    final snapshot = state.value;
    final size = MediaQuery.sizeOf(context);
    final inset = size.width < 600 || size.height < 620 ? 12.0 : 28.0;
    final largeText = MediaQuery.textScalerOf(context).scale(14) >= 24;
    final canConsult = _query == null && !_busy && snapshot != null;
    final suggestion = ref.watch(desktopSessionEnabledProvider)
        ? ref.watch(clipboardSuggestionProvider)
        : const <String>[];
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          headingLevel: 1,
          child: const Text(
            'Área de trabalho',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _link,
                focusNode: widget.linkFocus,
                enabled: _query == null && !_busy,
                decoration: const InputDecoration(
                  labelText: 'Link do YouTube',
                  hintText: 'Cole o link de um vídeo ou playlist',
                  prefixIcon: Icon(Icons.link, size: 18),
                  isDense: true,
                ),
                onSubmitted: (_) => _consult(),
              ),
            ),
            const SizedBox(width: 8),
            if (size.width >= 760 && !largeText)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                ),
                onPressed: canConsult ? _consultMultiple : null,
                icon: const Icon(Icons.playlist_add),
                label: const Text('Vários links'),
              )
            else
              IconButton(
                tooltip: 'Vários links',
                onPressed: canConsult ? _consultMultiple : null,
                icon: const Icon(Icons.playlist_add),
              ),
            const SizedBox(width: 8),
            if (largeText && size.width < 760)
              IconButton.filled(
                tooltip: 'Consultar',
                onPressed: canConsult ? _consult : null,
                icon: const Icon(Icons.search),
              )
            else
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: canConsult ? _consult : null,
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
        if (suggestion.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Card.outlined(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Link do YouTube detectado'),
                          Text('Nenhuma consulta ou download iniciado.'),
                        ],
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.onSurface,
                          ),
                          onPressed: ref
                              .read(clipboardSuggestionProvider.notifier)
                              .clear,
                          child: const Text('Ignorar'),
                        ),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.onSurface,
                          ),
                          onPressed:
                              !_busy && _query == null && snapshot != null
                              ? () => _useClipboard(suggestion)
                              : null,
                          child: const Text('Usar link'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_query != null || (_busy && !_resolvingConflicts))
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
      ],
    );
    if (snapshot != null) {
      return _workspace(
        snapshot,
        tasks.value ?? const [],
        run,
        tasks.hasError,
        batches,
        groups,
        current,
        header,
        inset,
      );
    }
    return ListView(
      padding: EdgeInsets.all(inset),
      children: [
        header,
        const SizedBox(height: 24),
        Center(
          child: state.hasError
              ? OutlinedButton(
                  onPressed: () => ref.invalidate(workspaceProvider),
                  child: const Text(
                    'Tentar abrir a lista de trabalho novamente',
                  ),
                )
              : const CircularProgressIndicator(),
        ),
      ],
    );
  }

  Widget _workspace(
    WorkspaceSnapshot snapshot,
    List<ExecutionTask> tasks,
    ExecutionView run,
    bool taskError,
    List<AuthorizedBatch> batches,
    List<QueueGroup> queueGroups,
    QueueOverview? currentBatch,
    Widget header,
    double inset,
  ) {
    final byId = {for (final task in tasks) task.id: task};
    final linked = snapshot.rows.map((row) => row.jobId).nonNulls.toSet();
    final visible = tasks
        .where(
          (task) =>
              !snapshot.hiddenJobs.contains(task.id) || _protected(task, run),
        )
        .toList();
    final legacy = visible.where((task) => !linked.contains(task.id)).toList();
    final eligibleJobs = {
      for (final task in visible)
        if (_eligible(task, run)) task.id,
    };
    final candidates = {
      for (final row in snapshot.rows)
        if (selectableWorkspaceRow(row)) row.id,
    };
    final selection = (
      rows: {
        for (final row in snapshot.rows)
          if (candidates.contains(row.id) && row.selected) row.id,
      },
      jobs: _markedJobs.intersection(eligibleJobs),
    );
    final selectedCount = selection.rows.length + selection.jobs.length;
    final selectedDuration = _selectionDuration([
      for (final row in snapshot.rows)
        if (selection.rows.contains(row.id)) row.video.durationMs,
      for (final id in selection.jobs) byId[id]?.durationMs,
    ]);
    final anyEligible = candidates.isNotEmpty || eligibleJobs.isNotEmpty;
    final needle = _search.trim().toLowerCase();
    bool matches(List<String?> sources) =>
        needle.isEmpty ||
        sources.nonNulls.any((value) => value.toLowerCase().contains(needle));
    final groups = <String?, List<_Entry>>{};
    for (final row in snapshot.rows) {
      (groups[row.playlistId] ??= []).add((row: row, task: byId[row.jobId]));
    }
    for (final task in legacy) {
      (groups[task.playlistId] ??= []).add((row: null, task: task));
    }
    final progressGroups = {
      for (final item in queueGroups) item.playlistId: item,
      for (final item in currentBatch?.groups ?? const <QueueGroup>[])
        item.playlistId: item,
    };
    for (final id in progressGroups.keys) {
      groups.putIfAbsent(id, () => []);
    }
    final playing = run.progress;
    final waiting = {
      for (final task in visible)
        if (run.authorized.contains(task.id) &&
            task.stage == ExecutionStage.waiting &&
            run.progressByJob[task.id]?.stage.running != true)
          task.id,
    };
    final resumable = batches.firstOrNull;
    final latest = currentBatch?.groups ?? const <QueueGroup>[];
    final authorizedCount = latest.fold(0, (sum, group) => sum + group.total);
    final succeededCount = latest.fold(
      0,
      (sum, group) => sum + group.succeeded,
    );
    final progress = authorizedCount == 0
        ? null
        : succeededCount / authorizedCount;
    final controller = ref.read(executionControllerProvider.notifier);
    final queueLabel = switch (run.transition) {
      BatchCommand.pause => 'Pausando…',
      BatchCommand.stop => 'Pausar',
      null =>
        run.active
            ? 'Pausar'
            : resumable != null
            ? 'Continuar fila'
            : 'Iniciar download ($selectedCount)',
    };
    final deadline = currentBatch?.retryNotBefore;
    final waitingForProvider =
        deadline != null && ref.watch(_providerPause(deadline));

    List<String> indicators(
      Iterable<_Entry> entries, {
      bool includeDone = true,
    }) {
      final totals = <String, int>{};
      for (final entry in entries) {
        final task = entry.task;
        if (task == null) {
          if (entry.row?.jobId == null) {
            totals.update('para planejar', (n) => n + 1, ifAbsent: () => 1);
          }
          continue;
        }
        final stage = run.progressByJob[task.id]?.stage ?? task.stage;
        if (!includeDone && stage == ExecutionStage.done) continue;
        final label = switch (stage) {
          ExecutionStage.waiting =>
            waiting.contains(task.id) ? 'na fila' : 'aguardando autorização',
          ExecutionStage.done => 'concluído',
          ExecutionStage.failed => 'com falha',
          ExecutionStage.cancelled => 'cancelado',
          ExecutionStage.paused => 'pausado',
          ExecutionStage.interrupted || ExecutionStage.blocked => 'bloqueado',
          _ => _stageLabel(stage, task).toLowerCase(),
        };
        totals.update(label, (n) => n + 1, ifAbsent: () => 1);
      }
      return [
        for (final MapEntry(key: label, value: value) in totals.entries)
          if ({
            'concluído',
            'bloqueado',
            'cancelado',
            'pausado',
          }.contains(label))
            _count(value, label)
          else
            '$value $label',
      ];
    }

    Iterable<_Entry> batchEntries(Iterable<int> members) sync* {
      for (final id in members) {
        if (byId[id] case final task?) yield (row: null, task: task);
      }
    }

    final result = <Widget Function()>[];
    for (final MapEntry(key: id, value: entries) in groups.entries) {
      final groupProgress = progressGroups[id];
      if (id != null) {
        entries.sort(
          (a, b) => (a.row?.position ?? a.task?.position ?? 0).compareTo(
            b.row?.position ?? b.task?.position ?? 0,
          ),
        );
      }
      final title = id == null
          ? 'Vídeos individuais'
          : entries
                    .map(
                      (entry) =>
                          entry.row?.playlistTitle ?? entry.task?.playlistTitle,
                    )
                    .nonNulls
                    .firstOrNull ??
                groupProgress?.title ??
                id;
      final filtered = entries
          .where(
            (entry) => matches([
              title,
              entry.row?.video.title ?? entry.task?.title,
              entry.row?.video.channel ?? entry.task?.channel,
            ]),
          )
          .toList();
      if (filtered.isEmpty && (groupProgress == null || !matches([title]))) {
        continue;
      }
      final expanded = needle.isNotEmpty || _expandedGroups.contains(id);
      final groupRows = {
        for (final entry in entries)
          if (candidates.contains(entry.row?.id)) entry.row!.id,
      };
      final groupJobs = {
        for (final entry in entries)
          if (eligibleJobs.contains(entry.task?.id)) entry.task!.id,
      };
      final eligible = groupRows.length + groupJobs.length;
      final marked =
          selection.rows.intersection(groupRows).length +
          selection.jobs.intersection(groupJobs).length;
      result.add(
        () => _groupHeader(
          id: id,
          title: title,
          expanded: expanded,
          summary: [
            if (groupProgress != null || entries.isNotEmpty)
              _count(groupProgress?.total ?? entries.length, 'vídeo'),
            if (groupProgress != null) ...[
              '${groupProgress.succeeded}/${groupProgress.total} concluídos',
              'Lote ${groupProgress.batchId}',
            ],
            _count(marked, 'selecionado'),
            ...indicators(
              groupProgress == null
                  ? entries
                  : batchEntries(groupProgress.jobs),
              includeDone: groupProgress == null,
            ),
          ].join(' · '),
          value: marked == 0
              ? false
              : marked == eligible
              ? true
              : null,
          progress: groupProgress == null
              ? null
              : groupProgress.succeeded / groupProgress.total,
          onSelect: _busy || eligible == 0
              ? null
              : (_) => _select(selection, (
                  rows: marked == eligible
                      ? selection.rows.difference(groupRows)
                      : {...selection.rows, ...groupRows},
                  jobs: marked == eligible
                      ? selection.jobs.difference(groupJobs)
                      : {...selection.jobs, ...groupJobs},
                )),
          actions: {
            if (id != null) ...{
              'Opções da playlist': _busy
                  ? null
                  : () => _output(snapshot, null, playlist: id),
              'Pasta da playlist': _busy
                  ? null
                  : () => _destination(
                      snapshot,
                      playlistId: id,
                      playlistTitle: title,
                    ),
            },
            'Remover grupo da lista': _busy
                ? null
                : () => _confirmGroupRemoval(id, title),
          },
        ),
      );
      if (expanded) {
        for (final entry in filtered) {
          result.add(() => _compactItem(snapshot, entry, run, selection));
        }
      }
    }
    final theme = Theme.of(context);
    final options = snapshot.settings.output.profile;
    final defaultDestination = ref
        .watch(defaultCatalogDestinationProvider)
        .value
        ?.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 16, inset, 4),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      header,
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _stat(
                            'Playlists',
                            groups.keys.nonNulls.length,
                            Icons.playlist_play,
                          ),
                          const SizedBox(width: 8),
                          _stat(
                            'Selecionados',
                            selectedCount,
                            Icons.check_box_outlined,
                          ),
                          const SizedBox(width: 8),
                          _stat(
                            'Concluídos',
                            visible
                                .where(
                                  (task) => task.stage == ExecutionStage.done,
                                )
                                .length,
                            Icons.check_circle_outline,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          _setting(
                            'Formato',
                            _format(options),
                            _busy ? null : () => _output(snapshot, null),
                            tooltip: 'Opções globais',
                          ),
                          const SizedBox(width: 8),
                          _setting(
                            'Qualidade',
                            _quality(options),
                            _busy ? null : () => _output(snapshot, null),
                          ),
                          const SizedBox(width: 8),
                          _setting(
                            'Destino',
                            _nonempty(snapshot.settings.destination) ??
                                defaultDestination ??
                                'Escolher pasta',
                            _busy ? null : () => _destination(snapshot),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _searchInput,
                        focusNode: widget.searchFocus,
                        decoration: const InputDecoration(
                          labelText: 'Pesquisar por título ou canal',
                          hintText: 'Pesquisar títulos, canais e playlists',
                          prefixIcon: Icon(Icons.search, size: 18),
                          isDense: true,
                        ),
                        onChanged: (value) => setState(() => _search = value),
                      ),
                      Wrap(
                        spacing: 4,
                        children: [
                          _workspaceAction(
                            'Marcar todos',
                            !_busy && anyEligible
                                ? () => _select(selection, (
                                    rows: candidates,
                                    jobs: eligibleJobs,
                                  ))
                                : null,
                          ),
                          _workspaceAction(
                            'Desmarcar todos',
                            !_busy && selectedCount > 0
                                ? () => _select(selection, (rows: {}, jobs: {}))
                                : null,
                          ),
                          _workspaceAction(
                            'Inverter seleção',
                            !_busy && anyEligible
                                ? () => _select(selection, (
                                    rows: candidates.difference(selection.rows),
                                    jobs: eligibleJobs.difference(
                                      selection.jobs,
                                    ),
                                  ))
                                : null,
                          ),
                          _workspaceAction(
                            'Selecionar somente novos',
                            !_busy && (snapshot.rows.isNotEmpty || anyEligible)
                                ? () => _inspect(
                                    snapshot,
                                    rows: candidates,
                                    onlyNew: true,
                                  )
                                : null,
                          ),
                          _workspaceAction(
                            'Verificar duplicidade',
                            !_busy && snapshot.rows.isNotEmpty
                                ? () => _inspect(snapshot, verifyAll: true)
                                : null,
                          ),
                        ],
                      ),
                      if (taskError)
                        const Text(
                          'Não foi possível consultar as tarefas registradas.',
                        ),
                      if (result.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              groups.isEmpty
                                  ? 'A lista de trabalho está vazia.'
                                  : 'Nenhum item corresponde à pesquisa.',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                sliver: SliverList.builder(
                  itemCount: result.length,
                  itemBuilder: (_, index) => result[index](),
                ),
              ),
            ],
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .42,
          ),
          child: SingleChildScrollView(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerLowest,
                border: Border(
                  top: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset, vertical: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (run.active || progress != null) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                progress != null
                                    ? '$succeededCount de $authorizedCount autorizados · ${_queuePercentage(progress)}'
                                    : playing == null
                                    ? 'Preparando execução…'
                                    : '${byId[playing.jobId]?.title ?? "Tarefa em execução"} · ${_stageLabel(playing.stage, byId[playing.jobId])}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (progress != null)
                        LinearProgressIndicator(
                          value: progress,
                          semanticsLabel: 'Progresso do lote',
                        ),
                    ],
                    if (authorizedCount > 0 || run.active)
                      Text(
                        [
                          ...indicators(
                            batchEntries(latest.expand((group) => group.jobs)),
                          ),
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (!run.active && resumable?.issue != null)
                      Text(
                        resumable!.issue!.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      children: [
                        Wrap(
                          children: [
                            Text(
                              _count(selectedCount, 'selecionado'),
                              style: theme.textTheme.labelLarge,
                            ),
                            if (selectedDuration.isNotEmpty)
                              Text(
                                ' · ${selectedDuration.join(' · ')}',
                                style: theme.textTheme.labelLarge,
                              ),
                            if (waiting.isNotEmpty || batches.isNotEmpty)
                              Text(
                                ' · ${waiting.length} na fila',
                                style: theme.textTheme.labelLarge,
                              ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            _workspaceAction(
                              'Limpar lista',
                              !_busy && groups.isNotEmpty ? _clear : null,
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: theme.colorScheme.onSurface,
                              ),
                              onPressed:
                                  run.active &&
                                      run.transition != BatchCommand.stop
                                  ? controller.cancel
                                  : null,
                              icon: const Icon(Icons.stop, size: 18),
                              label: Text(
                                run.transition == BatchCommand.stop
                                    ? 'Parando…'
                                    : 'Parar',
                              ),
                            ),
                            FilledButton.icon(
                              key: const ValueKey('workspace-start'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                              ),
                              onPressed: run.transition != null
                                  ? null
                                  : run.active
                                  ? controller.pause
                                  : _busy
                                  ? null
                                  : resumable != null
                                  ? waitingForProvider
                                        ? null
                                        : () => controller.start(
                                            resumable.pending,
                                            keepOriginal:
                                                resumable.keepOriginal,
                                            batchId: resumable.id,
                                          )
                                  : selectedCount == 0
                                  ? null
                                  : _startAction(
                                      snapshot,
                                      rows: selection.rows,
                                      jobs: selection.jobs,
                                    ),
                              icon: Icon(
                                run.active
                                    ? Icons.pause
                                    : resumable != null
                                    ? Icons.play_arrow
                                    : Icons.file_download_outlined,
                                size: 18,
                              ),
                              label: Text(queueLabel),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _stat(String label, int count, IconData icon) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Expanded(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          border: Border.all(color: colors.outlineVariant),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 18, color: colors.secondary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '$count',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.secondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _setting(
    String label,
    String value,
    VoidCallback? action, {
    String? tooltip,
  }) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 3, bottom: 4),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall,
            ),
          ),
          Tooltip(
            message: tooltip ?? '$label: $value',
            child: OutlinedButton(
              onPressed: action,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: theme.colorScheme.onSurface,
                backgroundColor: theme.colorScheme.surfaceContainerLow,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
                side: BorderSide(color: theme.colorScheme.outlineVariant),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.keyboard_arrow_down, size: 16),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmGroupRemoval(String? id, String title) async {
    final confirmed = await workspaceConfirm(
      context,
      title: 'Remover $title da lista?',
      message:
          'Arquivos e histórico serão preservados. Itens protegidos permanecerão na lista.',
      label: 'Remover grupo',
    );
    if (mounted && confirmed) await _remove(group: (playlistId: id));
  }

  Widget _groupHeader({
    required String? id,
    required String title,
    required bool expanded,
    required String summary,
    required bool? value,
    required double? progress,
    required ValueChanged<bool?>? onSelect,
    required Map<String, VoidCallback?> actions,
  }) {
    final theme = Theme.of(context);
    final successColor = theme.brightness == Brightness.dark
        ? const Color(0xff4ade80)
        : const Color(0xff15803d);
    final filtered = _search.trim().isNotEmpty;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: theme.colorScheme.outlineVariant),
    );
    return Padding(
      key: ValueKey('workspace-group-${id ?? "individual"}'),
      padding: const EdgeInsets.only(bottom: 6, top: 4),
      child: Material(
        color: theme.colorScheme.surfaceContainerLow,
        shape: shape,
        child: Column(
          children: [
            Row(
              children: [
                Semantics(
                  label: 'Selecionar $title',
                  child: Checkbox(
                    tristate: true,
                    value: value,
                    onChanged: onSelect,
                  ),
                ),
                Expanded(
                  child: Semantics(
                    expanded: expanded,
                    child: InkWell(
                      onTap: filtered
                          ? null
                          : () => setState(() {
                              if (!_expandedGroups.remove(id)) {
                                _expandedGroups.add(id);
                              }
                            }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: theme.colorScheme.secondaryContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: SizedBox(
                                width: 36,
                                height: 36,
                                child: Icon(
                                  id == null
                                      ? Icons.video_library_outlined
                                      : Icons.playlist_play,
                                  size: 20,
                                  color: theme.colorScheme.secondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    style: theme.textTheme.titleSmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    summary,
                                    style: theme.textTheme.bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            if (progress != null)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                child: Text(
                                  _queuePercentage(progress),
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w600,
                                    color: progress == 1
                                        ? successColor
                                        : theme.brightness == Brightness.dark
                                        ? const Color(0xff38bdf8)
                                        : const Color(0xff0369a1),
                                  ),
                                ),
                              ),
                            Icon(
                              expanded ? Icons.expand_less : Icons.expand_more,
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                _menu(actions, 'Opções de $title'),
              ],
            ),
            if (progress != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 7,
                  borderRadius: BorderRadius.circular(8),
                  color: progress == 1 ? successColor : null,
                  semanticsLabel: 'Progresso de $title',
                  semanticsValue: _queuePercentage(progress),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _taskInfo(
    WorkspaceSnapshot snapshot,
    ExecutionTask? task,
    ExecutionView run, {
    int? jobId,
    VoidCallback? beforeRetry,
  }) {
    final id = task?.id ?? jobId;
    final live = run.progressByJob[id];
    final progress = live?.stage.running == true ? live : null;
    return ExecutionDetails(
      task: task,
      progress: progress,
      authorized: run.authorized.contains(id),
      cancel:
          progress != null &&
              run.active &&
              progress.stage != ExecutionStage.publishing
          ? () => ref.read(executionControllerProvider.notifier).cancelItem(id!)
          : null,
      retry:
          task != null &&
              !run.active &&
              task.retryAttempt != null &&
              !task.requiresReconciliation
          ? () {
              beforeRetry?.call();
              _retry(snapshot, task);
            }
          : null,
    );
  }

  Widget _compactItem(
    WorkspaceSnapshot snapshot,
    _Entry entry,
    ExecutionView run,
    _Selection selection,
  ) {
    final row = entry.row;
    final task = entry.task;
    final video = row?.video;
    final editable = row != null && row.jobId == null;
    final canSelect = editable
        ? selectableWorkspaceRow(row)
        : _eligible(task, run);
    final title = video?.title ?? task?.title ?? 'Título desconhecido';
    final jobProgress = run.progressByJob[task?.id];
    final progress = jobProgress?.stage.running == true ? jobProgress : null;
    final plan = _plans[row?.id];
    final stage = progress?.stage ?? task?.stage;
    final controller = ref.read(executionControllerProvider.notifier);
    final activeMember = ref
        .read(executionControllerProvider)
        .authorized
        .contains(task?.id);
    final details = [
      video?.channel ?? task?.channel,
      if ((video?.durationMs ?? task?.durationMs) case final duration?)
        _duration(duration),
      if (editable)
        _profile(snapshot.outputFor(row).profile)
      else
        task?.profile,
    ].nonNulls.join(' · ');
    final status = stage != null
        ? (stage == ExecutionStage.waiting
              ? (run.authorized.contains(task?.id)
                    ? 'Na fila'
                    : 'Aguardando autorização')
              : _stageLabel(stage, task))
        : plan?.state.label ??
              (snapshot.redownload.contains(row?.id)
                  ? 'Novo download disponível'
                  : null) ??
              (video?.availability == Availability.unavailable
                  ? 'Indisponível'
                  : 'Na lista');
    final colors = Theme.of(context).colorScheme;
    final selected = editable
        ? selection.rows.contains(row.id)
        : selection.jobs.contains(task?.id);
    return Padding(
      key: row != null ? ValueKey(row.id) : ValueKey('job-${task!.id}'),
      padding: const EdgeInsets.only(left: 12, bottom: 4),
      child: Material(
        color: selected ? colors.secondaryContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(9),
        child: Row(
          children: [
            Expanded(
              child: CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: selected,
                onChanged: _busy || !canSelect
                    ? null
                    : (value) => _mark(
                        selection,
                        editable ? row.id : task!.id,
                        value == true,
                        job: !editable,
                      ),
                title: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: SizedBox(
                        width: 48,
                        height: 29,
                        child: CatalogThumbnail(video?.thumbnail),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          if (details.isNotEmpty)
                            Text(
                              details,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          if (progress != null)
                            LinearProgressIndicator(value: progress.fraction),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 148),
              child: Text(
                status,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
            _menu({
              'Ver detalhes': () => _showDetails(snapshot, entry, title),
              if (video?.id case final videoId?)
                'Legendas': () => showDialog<void>(
                  context: context,
                  builder: (_) => SubtitleDialog(
                    videoId: videoId,
                    title: title,
                    destination: plan?.file == null
                        ? row?.destination ??
                              snapshot.folders[row?.playlistId]?.destination ??
                              ref
                                  .read(defaultCatalogDestinationProvider)
                                  .value
                                  ?.value ??
                              ''
                        : p.windows.dirname(plan!.file!.value),
                  ),
                ),
              if (task != null &&
                  run.active &&
                  activeMember &&
                  (stage == ExecutionStage.waiting ||
                      stage == ExecutionStage.paused ||
                      stage?.running == true) &&
                  stage != ExecutionStage.publishing) ...{
                if (stage != ExecutionStage.paused)
                  'Pausar vídeo': run.transition == null
                      ? () => controller.pauseItem(task.id)
                      : null,
                'Cancelar vídeo': run.transition == null
                    ? () => controller.cancelItem(task.id)
                    : null,
              },
              if (task != null &&
                  !run.active &&
                  (run.authorized.contains(task.id) ||
                      stage == ExecutionStage.paused) &&
                  !task.requiresReconciliation &&
                  {
                    ExecutionStage.waiting,
                    ExecutionStage.paused,
                  }.contains(stage))
                'Cancelar vídeo': () => controller.cancelItem(task.id),
              if (task != null && stage == ExecutionStage.paused)
                'Continuar vídeo':
                    run.transition == null && (!run.active || activeMember)
                    ? () => controller.resumeItem(task.id)
                    : null,
              if (task != null &&
                  !run.active &&
                  !task.requiresReconciliation &&
                  {
                    ExecutionStage.failed,
                    ExecutionStage.cancelled,
                    ExecutionStage.blocked,
                  }.contains(stage))
                'Tentar novamente': () => controller.resumeItem(task.id),
              if (editable && canSelect) ...{
                'Opções do item': _busy ? null : () => _output(snapshot, row),
                'Destino do item': _busy
                    ? null
                    : () => _destination(snapshot, row: row),
                'Consultar detalhes': _busy || _query != null
                    ? null
                    : () => _details(row),
                if (plan?.state == PlanState.conflict ||
                    plan?.state == PlanState.unknown ||
                    plan?.state == PlanState.pathIssue ||
                    row.decision != null)
                  'Tratar conflito': _busy ? null : () => _decision(row, plan),
                if (plan?.reusable != null || row.reuse)
                  (row.reuse
                      ? 'Desautorizar reaproveitamento'
                      : 'Autorizar reaproveitamento'): _busy
                      ? null
                      : () => _edit(row, reuse: !row.reuse),
              },
              if (!editable && _eligible(task, run))
                'Iniciar tarefa': _busy || run.active
                    ? null
                    : _startAction(snapshot, jobs: {task!.id}),
              if (row != null &&
                  video?.id != null &&
                  video?.availability != Availability.unavailable)
                'Outra saída': _busy
                    ? null
                    : () => _change((store) => store.duplicate(row.id)),
              if ((editable || task != null) && !_protected(task, run))
                'Remover da lista': _busy
                    ? null
                    : () => _remove(
                        row: row?.id,
                        job: row == null ? task?.id : null,
                      ),
            }, 'Ações de $title'),
          ],
        ),
      ),
    );
  }

  Widget _menu(Map<String, VoidCallback?> actions, String tooltip) =>
      PopupMenuButton<String>(
        tooltip: tooltip,
        icon: const Icon(Icons.more_horiz, size: 19),
        onSelected: (value) => actions[value]?.call(),
        itemBuilder: (_) => [
          for (final entry in actions.entries)
            PopupMenuItem(
              value: entry.key,
              enabled: entry.value != null,
              child: Text(entry.key),
            ),
        ],
      );

  Future<void> _showDetails(
    WorkspaceSnapshot snapshot,
    _Entry entry,
    String title,
  ) {
    final row = entry.row;
    final plan = _plans[row?.id];
    final lines = [
      row?.playlistTitle,
      row?.destination ?? snapshot.folders[row?.playlistId]?.destination,
      plan?.notice,
      plan?.file?.value,
      if (plan?.reusable case final source?)
        'Origem para reaproveitar: ${source.value}',
    ].nonNulls;
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in lines) SelectableText(line),
                Consumer(
                  builder: (context, ref, _) {
                    final jobId = entry.task?.id ?? row?.jobId;
                    final latest =
                        ref
                            .watch(executionTasksProvider)
                            .value
                            ?.where((task) => task.id == jobId)
                            .firstOrNull ??
                        entry.task;
                    return _taskInfo(
                      snapshot,
                      latest,
                      ref.watch(executionControllerProvider),
                      jobId: jobId,
                      beforeRetry: () => Navigator.pop(context),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }
}

typedef _Entry = ({WorkspaceRow? row, ExecutionTask? task});

typedef _Selection = ({Set<int> rows, Set<int> jobs});

Widget _workspaceAction(String label, VoidCallback? action) => Builder(
  builder: (context) => TextButton(
    style: TextButton.styleFrom(
      minimumSize: const Size(0, 36),
      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
      visualDensity: VisualDensity.standard,
    ),
    onPressed: action,
    child: Text(label),
  ),
);

String? _nonempty(String value) => value.isEmpty ? null : value;

String _count(int value, String singular, [String? plural]) =>
    '$value ${value == 1 ? singular : plural ?? '${singular}s'}';

List<String> _selectionDuration(Iterable<int?> durations) {
  var milliseconds = 0;
  var known = 0;
  var unknown = 0;
  for (final duration in durations) {
    if (duration == null || duration < 0) {
      unknown++;
    } else {
      milliseconds += duration;
      known++;
    }
  }
  final seconds = milliseconds ~/ 1000;
  final hours = seconds ~/ 3600;
  final minutes = seconds ~/ 60 % 60;
  final label = [
    if (hours > 0) '${hours}h',
    if (minutes > 0) '${minutes}min',
    if (seconds % 60 > 0 || seconds == 0) '${seconds % 60}s',
  ].join(' ');
  return [
    if (known > 0) '$label de duração${unknown > 0 ? ' conhecida' : ''}',
    if (unknown > 0) '$unknown sem duração',
  ];
}

String _duration(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

String _profile(OutputProfile profile) =>
    '${_format(profile)} · ${_quality(profile)}';

String _format(OutputProfile profile) =>
    profile.format == 'original' ? 'Original' : profile.format.toUpperCase();

String _queuePercentage(double fraction) {
  if (fraction >= 1) return '100%';
  final scaled = (fraction * 100).clamp(0.0, 99.9);
  final text = scaled.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  return '${text.replaceFirst('.', ',')}%';
}

String _quality(OutputProfile profile) => switch (profile.quality) {
  VideoQuality.original => 'Melhor disponível',
  VideoQuality.high => 'Alta',
  VideoQuality.medium => 'Média',
  VideoQuality.low => 'Baixa',
  null => '${profile.bitrate} kbps',
};

String _stageLabel(ExecutionStage stage, ExecutionTask? task) =>
    stage == ExecutionStage.merging &&
        task?.profile.startsWith('Original') == true
    ? 'Unificando sem conversão'
    : stage.label;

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
  QueryProblem.providerLimit =>
    'O YouTube suspendeu as solicitações. Aguarde o período informado.',
  QueryProblem.transient => 'O YouTube retornou uma falha temporária.',
  QueryProblem.authentication =>
    'O YouTube exige autenticação para esta consulta.',
  QueryProblem.robot => 'O YouTube exige verificação humana.',
  QueryProblem.captcha => 'O YouTube exige CAPTCHA.',
  QueryProblem.accessSourceChanged =>
    'A fonte autorizada mudou. Confira Acesso ao YouTube em Configurações.',
  QueryProblem.sessionExpired =>
    'A sessão expirou. Revise a fonte autorizada e teste o acesso.',
  QueryProblem.accessDenied => 'O YouTube recusou o acesso ao conteúdo.',
  QueryProblem.invalidJson => 'O motor retornou metadados em formato inválido.',
  QueryProblem.incomplete => 'O motor retornou metadados incompletos.',
  QueryProblem.limit =>
    'A resposta excedeu o limite da consulta. Os resultados parciais foram descartados.',
  QueryProblem.engine => 'O yt-dlp não concluiu a consulta.',
};
