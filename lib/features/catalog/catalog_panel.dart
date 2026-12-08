import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/metadata.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/youtube_link.dart';
import '../../services/catalog/youtube_metadata_service.dart';
import '../../services/process/process_runner.dart';
import '../downloads/execution_controller.dart';
import 'catalog_providers.dart';
import 'output_editor.dart';

class CatalogPanel extends ConsumerStatefulWidget {
  const CatalogPanel({super.key, this.preferPlaylist = false});
  final bool preferPlaylist;
  @override
  ConsumerState<CatalogPanel> createState() => _CatalogPanelState();
}

class _CatalogPanelState extends ConsumerState<CatalogPanel> {
  final _link = TextEditingController();
  final _destination = TextEditingController();
  final _folder = TextEditingController();
  final _filter = TextEditingController();
  final _selection = CatalogSelection();
  final _individual = <int, OutputOptions>{};
  final _decisions = <int, PathDecision>{};
  final _reuse = <int>{};
  var _global = OutputOptions();
  var _folderDecision = ConflictChoice.none;
  var _statuses = <int, PlannedItem>{};
  var _search = '';
  var _planning = false;
  String? _message;
  ProcessCancellation? _query;
  CatalogResult? _result;

  bool get _busy => _query != null || _planning;

  @override
  void dispose() {
    _query?.cancel();
    _link.dispose();
    _destination.dispose();
    _folder.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _consult() async {
    if (_busy) return;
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
      if (!mounted || kind == null || _busy) return;
      setState(() => _result = null);
      final result = await _retrieve(link, kind);
      if (result == null || !mounted) return;
      setState(() {
        _result = result;
        _selection.none();
        if (result.playlistId == null) _selection.all(result.items);
        _individual.clear();
        _decisions.clear();
        _reuse.clear();
        _folder.clear();
        _folderDecision = ConflictChoice.none;
        _statuses.clear();
        _filter.clear();
        _search = '';
        _message = null;
      });
      if (_destination.text.isEmpty) {
        try {
          final destination = await ref.read(
            defaultCatalogDestinationProvider.future,
          );
          if (mounted && _destination.text.isEmpty) {
            _destination.text = destination?.value ?? '';
          }
        } catch (_) {
          if (mounted) {
            setState(
              () => _message =
                  'Escolha uma pasta de destino para planejar as tarefas.',
            );
          }
        }
      }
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
    ValueChanged<QueryProblem>? onFailure,
  }) async {
    final cancellation = ProcessCancellation();
    setState(() {
      _query = cancellation;
      _message = null;
    });
    try {
      final service = ref.read(metadataServiceProvider);
      final repository = ref.read(catalogRepositoryProvider);
      final metadata = await service.query(link, kind, cancellation);
      if (cancellation.isCancelled) {
        throw const QueryFailure(QueryProblem.cancelled);
      }
      return await repository.saveMetadata(metadata);
    } on QueryFailure catch (error) {
      if (mounted) {
        setState(() => _message = _failure(error.problem));
        onFailure?.call(error.problem);
        if (error.problem == QueryProblem.videoUnavailable &&
            link.videoId != null) {
          try {
            await ref
                .read(catalogRepositoryProvider)
                .saveMetadata(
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
          } catch (_) {
            // A indisponibilidade continua indicada mesmo se o banco estiver inacessível.
          }
        }
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message =
              'Não foi possível concluir a consulta. Verifique o diagnóstico em Configurações.',
        );
      }
    } finally {
      if (mounted) setState(() => _query = null);
    }
    return null;
  }

  Future<void> _details(CatalogItem item) async {
    final id = item.video.id;
    if (_busy || id == null || !selectable(item)) return;
    final result = await _retrieve(
      YoutubeLink.parse('https://www.youtube.com/watch?v=$id'),
      QueryKind.video,
      onFailure: (problem) {
        if (problem == QueryProblem.videoUnavailable) {
          _updateDetails(
            id,
            VideoMetadata(id: id, availability: Availability.unavailable),
          );
        }
      },
    );
    if (!mounted || result == null) return;
    _updateDetails(id, result.items.single.video);
    final updated = _result!.items.firstWhere(
      (value) => value.position == item.position,
    );
    await _output(updated);
  }

  void _updateDetails(String id, VideoMetadata video) {
    final old = _result!;
    setState(() {
      _result = CatalogResult(
        [
          for (final entry in old.items)
            if (entry.video.id == id)
              (position: entry.position, video: video.withPrevious(entry.video))
            else
              entry,
        ],
        playlistId: old.playlistId,
        title: old.title,
        knownCount: old.knownCount,
        omittedPositions: old.omittedPositions,
      );
      if (video.availability == Availability.unavailable) {
        _selection.positions.removeAll(
          old.items
              .where((item) => item.video.id == id)
              .map((item) => item.position),
        );
      }
      _statuses.clear();
    });
  }

  Future<void> _output(CatalogItem? item) async {
    final options = await showDialog<OutputOptions>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          item == null ? 'Opções globais de saída' : 'Opções do item',
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: OutputEditor(
              options: item == null
                  ? _global
                  : _individual[item.position] ?? _global,
              videos: item == null
                  ? _result!.items.map((item) => item.video).toList()
                  : [item.video],
              onApply: (options) => Navigator.pop(context, options),
              onReset: item != null && _individual.containsKey(item.position)
                  ? () {
                      setState(() {
                        _individual.remove(item.position);
                        _statuses.clear();
                      });
                      Navigator.pop(context);
                    }
                  : null,
            ),
          ),
        ),
      ),
    );
    if (!mounted || options == null) return;
    setState(() {
      if (item == null) {
        _global = options;
      } else {
        _individual[item.position] = options;
      }
      _statuses.clear();
    });
  }

  Future<void> _pickDirectory() async {
    try {
      final selected = await const MethodChannel(
        'mediaflow/windows_paths',
      ).invokeMethod<String>('pickDirectory');
      if (mounted && selected != null && selected.isNotEmpty) {
        setState(() {
          _destination.text = selected;
          _statuses.clear();
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Informe a pasta de destino no campo de texto.',
        );
      }
    }
  }

  PlanningRequest _request() => PlanningRequest(
    catalog: _result!,
    destination: WindowsPath.parse(_destination.text.trim()),
    global: _global,
    selected: _selection.positions,
    individual: _individual,
    decisions: _decisions,
    reuse: _reuse,
    folderName: _folder.text.isEmpty ? null : _folder.text,
    folderDecision: _folderDecision,
  );

  Future<void> _inspect({bool onlyNew = false, bool all = false}) async {
    if (_busy) return;
    setState(() {
      _planning = true;
      _message = null;
    });
    try {
      final request = _request();
      final planner = ref.read(downloadPlannerProvider);
      final plans = await planner.preview(request, all: all || onlyNew);
      if (!mounted) return;
      setState(() {
        _statuses = {for (final plan in plans) plan.item.position: plan};
        if (onlyNew) _selection.newOnly(plans);
        if (plans.isEmpty) _message = 'Selecione os itens que deseja planejar.';
      });
      if (all || onlyNew || plans.isEmpty) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => _previewDialog(plans),
      );
      if (!mounted || confirmed != true) return;
      final result = await planner.confirm(request, plans);
      if (!mounted) return;
      ref.invalidate(queuedPlansProvider);
      ref.invalidate(executionTasksProvider);
      setState(() {
        _statuses.removeWhere(
          (position, _) => request.selected.contains(position),
        );
        _message =
            '${result.added} adicionados · ${result.ignored} ignorados · ${result.blocked} bloqueados. '
            'Veja as tarefas registradas em Downloads.';
      });
      try {
        final refreshed = await planner.preview(request);
        if (mounted) {
          setState(
            () => _statuses.addEntries(
              refreshed.map((plan) => MapEntry(plan.item.position, plan)),
            ),
          );
        }
      } catch (_) {
        // A fila já foi registrada. A duplicidade poderá ser verificada novamente.
      }
    } on FormatException catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _message =
              'Não foi possível verificar ou registrar as tarefas. Consulte o diagnóstico.',
        );
      }
    } finally {
      if (mounted) setState(() => _planning = false);
    }
  }

  Widget _previewDialog(List<PlannedItem> plans) => AlertDialog(
    title: const Text('Prévia dos arquivos'),
    content: SizedBox(
      width: 620,
      height: 320,
      child: ListView.builder(
        itemCount: plans.length,
        itemBuilder: (context, index) {
          final plan = plans[index];
          return ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: SelectableText(
              plan.file?.value ??
                  plan.item.video.title ??
                  'Título desconhecido',
            ),
            subtitle: Text(
              [
                plan.state.label,
                ?plan.notice,
                if (plan.useReuse) 'Reaproveitamento autorizado',
              ].join(' · '),
            ),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Voltar e ajustar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Registrar tarefas'),
      ),
    ],
  );

  Future<void> _decision(CatalogItem item, PlannedItem? plan) async {
    final previous = _decisions[item.position];
    var newName = previous?.name ?? '';
    final decision = await showDialog<PathDecision>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Decisão de conflito'),
        content: TextFormField(
          initialValue: newName,
          decoration: const InputDecoration(
            labelText: 'Nome alternativo sem a extensão',
          ),
          onChanged: (value) => newName = value,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Voltar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, (
              choice: ConflictChoice.ignore,
              name: null,
            )),
            child: const Text('Ignorar'),
          ),
          if (plan?.state == PlanState.conflict ||
              plan?.state == PlanState.unknown)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, (
                choice: ConflictChoice.replace,
                name: null,
              )),
              child: const Text('Substituir'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, (
              choice: ConflictChoice.rename,
              name: newName,
            )),
            child: const Text('Renomear'),
          ),
        ],
      ),
    );
    if (!mounted || decision == null) return;
    setState(() {
      _decisions[item.position] = decision;
      _statuses.remove(item.position);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(executionControllerProvider, (previous, next) {
      if (previous?.active == true &&
          !next.active &&
          _result != null &&
          _destination.text.trim().isNotEmpty) {
        _inspect(all: true);
      }
    });
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.preferPlaylist)
          Text(
            'Consulta de playlists',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        TextField(
          controller: _link,
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: 'Link do YouTube',
            hintText: 'Cole o link de um vídeo ou playlist',
          ),
          onSubmitted: (_) => _consult(),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _consult,
              icon: const Icon(Icons.search),
              label: const Text('Consultar'),
            ),
            if (_query != null) ...[
              const Text('Consultando metadados…'),
              OutlinedButton(
                onPressed: _query!.cancel,
                child: const Text('Cancelar'),
              ),
            ],
          ],
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(),
          ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Semantics(liveRegion: true, child: Text(_message!)),
          ),
        if (result != null) ...[
          const SizedBox(height: 24),
          ..._results(result),
        ],
      ],
    );
  }

  List<Widget> _results(CatalogResult result) {
    final playlists = result.playlistId != null;
    final shown = _selection.search(result.items, _search);
    return [
      if (playlists) ...[
        Text(
          result.title ?? 'Título da playlist desconhecido',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          '${result.items.length - result.omittedPositions} itens recebidos · ${_selection.positions.length} selecionados',
        ),
        if (result.omittedPositions > 0)
          Text(
            '${result.omittedPositions} posições da lista vieram sem dados.',
          ),
        if (result.knownCount == null)
          const Text('Total informado pela origem: desconhecido.'),
        const SizedBox(height: 12),
        TextField(
          controller: _filter,
          decoration: const InputDecoration(
            labelText: 'Pesquisar por título ou canal',
            prefixIcon: Icon(Icons.search),
          ),
          onChanged: (value) => setState(() => _search = value),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _selection.all(result.items)),
              child: const Text('Marcar todos'),
            ),
            TextButton(
              onPressed: _busy ? null : () => setState(_selection.none),
              child: const Text('Desmarcar todos'),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _selection.invert(result.items)),
              child: const Text('Inverter seleção'),
            ),
            TextButton(
              onPressed: _busy ? null : () => _inspect(onlyNew: true),
              child: const Text('Selecionar somente novos'),
            ),
          ],
        ),
      ],
      if (shown.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Text('Nenhum item corresponde à pesquisa.'),
        ),
      if (playlists && shown.isNotEmpty)
        SizedBox(
          height: math.min(450.0, 110.0 * shown.length + 20),
          child: ListView.builder(
            key: PageStorageKey(result.playlistId),
            itemCount: shown.length,
            itemBuilder: (context, index) =>
                _tile(shown[index], playlist: true),
          ),
        ),
      if (!playlists && shown.isNotEmpty) _tile(shown.single, playlist: false),
      const SizedBox(height: 12),
      TextField(
        controller: _destination,
        enabled: !_busy,
        decoration: InputDecoration(
          labelText: 'Pasta de destino',
          suffixIcon: IconButton(
            tooltip: 'Escolher pasta',
            onPressed: _busy ? null : _pickDirectory,
            icon: const Icon(Icons.folder_open_outlined),
          ),
        ),
        onChanged: (_) => setState(_statuses.clear),
      ),
      if (playlists) ...[
        const SizedBox(height: 8),
        TextField(
          controller: _folder,
          enabled: !_busy,
          decoration: InputDecoration(
            labelText: 'Nome alternativo da subpasta',
            hintText: result.title,
          ),
          onChanged: (_) => setState(() {
            _folderDecision = ConflictChoice.none;
            _statuses.clear();
          }),
        ),
        if (_statuses.values.any(
              (plan) =>
                  plan.notice?.contains('associada a outra playlist') ?? false,
            ) ||
            _folderDecision != ConflictChoice.none)
          _folderChoices(),
      ],
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: _busy ? null : () => _output(null),
            child: const Text('Opções globais'),
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => _inspect(all: true),
            child: const Text('Verificar duplicidade'),
          ),
          FilledButton(
            onPressed: _busy || _selection.positions.isEmpty ? null : _inspect,
            child: const Text('Revisar seleção'),
          ),
        ],
      ),
    ];
  }

  Widget _folderChoices() => Wrap(
    spacing: 6,
    runSpacing: 4,
    children: [
      TextButton(
        onPressed: _busy
            ? null
            : () => setState(() => _folderDecision = ConflictChoice.replace),
        child: const Text('Usar esta pasta mesmo assim'),
      ),
      TextButton(
        onPressed: _busy
            ? null
            : () => setState(() => _folderDecision = ConflictChoice.ignore),
        child: const Text('Ignorar esta playlist'),
      ),
      if (_folderDecision != ConflictChoice.none)
        TextButton(
          onPressed: _busy
              ? null
              : () => setState(() => _folderDecision = ConflictChoice.none),
          child: const Text('Limpar decisão da pasta'),
        ),
    ],
  );

  Widget _tile(CatalogItem item, {required bool playlist}) {
    final video = item.video;
    final plan = _statuses[item.position];
    final enabled = selectable(item);
    final options = _individual[item.position] ?? _global;
    final duration = video.durationMs == null
        ? 'Duração desconhecida'
        : _duration(video.durationMs!);
    final resolution = options.resolutionFor(video);
    final channel = video.channel ?? 'Canal desconhecido';
    return Card(
      key: ValueKey(item.position),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              value: _selection.positions.contains(item.position),
              onChanged: !enabled || _busy
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        _selection.positions.add(item.position);
                      } else {
                        _selection.positions.remove(item.position);
                      }
                    }),
              title: Text(
                '${playlist ? "${item.position}. " : ""}${video.title ?? "Título desconhecido"}',
              ),
              subtitle: Text(
                [
                  channel,
                  duration,
                  switch (video.availability) {
                    Availability.available => 'Disponível',
                    Availability.unavailable => 'Indisponível',
                    Availability.unknown =>
                      'Disponibilidade ainda não verificada',
                  },
                  plan?.state.label ?? 'Duplicidade ainda não verificada',
                  if (!playlist) 'ID YouTube: ${video.id ?? "desconhecido"}',
                  if (!playlist)
                    video.heights?.isNotEmpty == true
                        ? 'Resoluções: ${video.heights!.join(", ")}p'
                        : 'Resoluções desconhecidas',
                  if (!playlist)
                    video.formats == null
                        ? 'Formatos desconhecidos'
                        : 'Formatos: ${video.formats!.map((f) => f.extension).nonNulls.toSet().join(", ")}',
                  if (resolution != null && options.profile.format == 'mp4')
                    '${resolution}p disponíveis para este perfil',
                  if (_individual.containsKey(item.position))
                    'Opções individuais',
                  ?plan?.notice,
                  if (plan?.reusable != null)
                    'Origem para reaproveitar: ${plan!.reusable!.value}',
                ].join(' · '),
              ),
              secondary: video.thumbnail == null
                  ? null
                  : Image.network(
                      video.thumbnail.toString(),
                      width: 72,
                      height: 42,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.image_not_supported_outlined),
                    ),
            ),
            if (enabled)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Wrap(
                  spacing: 6,
                  children: [
                    TextButton(
                      onPressed: _busy ? null : () => _output(item),
                      child: const Text('Opções do item'),
                    ),
                    if (playlist)
                      TextButton(
                        onPressed: _busy ? null : () => _details(item),
                        child: const Text('Consultar detalhes'),
                      ),
                    if (plan?.state == PlanState.conflict ||
                        plan?.state == PlanState.unknown ||
                        plan?.state == PlanState.pathIssue ||
                        _decisions.containsKey(item.position))
                      TextButton(
                        onPressed: _busy ? null : () => _decision(item, plan),
                        child: const Text('Tratar conflito'),
                      ),
                    if (_decisions.containsKey(item.position))
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                _decisions.remove(item.position);
                                _statuses.remove(item.position);
                              }),
                        child: const Text('Limpar decisão'),
                      ),
                    if (plan?.reusable != null)
                      FilterChip(
                        label: const Text('Autorizar reaproveitamento'),
                        selected: _reuse.contains(item.position),
                        onSelected: _busy
                            ? null
                            : (selected) => setState(() {
                                if (selected) {
                                  _reuse.add(item.position);
                                } else {
                                  _reuse.remove(item.position);
                                }
                              }),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _duration(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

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
