import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/planning.dart';
import '../../domain/catalog/workspace.dart';
import '../../domain/execution/execution.dart';

Future<bool> workspaceConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String label,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    ) ==
    true;

Future<PathDecision?> showPathDecision(
  BuildContext context,
  PathDecision? previous,
  PlannedItem? plan,
) {
  var name = previous?.name ?? '';
  return showDialog<PathDecision>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Decisão de conflito'),
      content: TextFormField(
        initialValue: name,
        decoration: const InputDecoration(
          labelText: 'Nome alternativo sem a extensão',
        ),
        onChanged: (value) => name = value,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Voltar'),
        ),
        if (previous != null)
          TextButton(
            onPressed: () => Navigator.pop(context, (
              choice: ConflictChoice.none,
              name: null,
            )),
            child: const Text('Limpar decisão'),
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
            name: name,
          )),
          child: const Text('Renomear'),
        ),
      ],
    ),
  );
}

class WorkspacePreview extends StatelessWidget {
  const WorkspacePreview({
    super.key,
    required this.snapshot,
    required this.plans,
    required this.legacy,
  });
  final WorkspaceSnapshot snapshot;
  final List<PlannedItem> plans;
  final List<ExecutionTask> legacy;

  @override
  Widget build(BuildContext context) {
    final rows = {for (final row in snapshot.rows) row.id: row};
    final included =
        plans.where((plan) => registrable(plan.state)).length + legacy.length;
    return AlertDialog(
      title: const Text('Prévia dos arquivos'),
      content: SizedBox(
        width: 620,
        height: 340,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$included autorizáveis · ${plans.length + legacy.length - included} fora da execução',
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: plans.length + legacy.length,
                itemBuilder: (context, index) {
                  if (index >= plans.length) {
                    final task = legacy[index - plans.length];
                    return ListTile(
                      title: Text(task.title),
                      subtitle: Text(
                        [
                          task.profile,
                          'Tarefa registrada',
                          ?task.plannedPath,
                        ].join(' · '),
                      ),
                    );
                  }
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
                        ?rows[plan.item.position]?.playlistTitle,
                        plan.state.label,
                        if (!registrable(plan.state)) 'Fora da execução',
                        ?plan.notice,
                        if (plan.useReuse) 'Reaproveitamento autorizado',
                      ].join(' · '),
                    ),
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
          child: const Text('Voltar e ajustar'),
        ),
        FilledButton(
          onPressed: included == 0 ? null : () => Navigator.pop(context, true),
          child: const Text('Confirmar e iniciar'),
        ),
      ],
    );
  }
}

typedef WorkspaceFolderEdit = ({
  String destination,
  String folder,
  ConflictChoice decision,
  bool keep,
});

class WorkspaceDestinationDialog extends StatefulWidget {
  const WorkspaceDestinationDialog({
    super.key,
    required this.playlist,
    required this.global,
    required this.destination,
    required this.folder,
    required this.playlistTitle,
    required this.decision,
    required this.keep,
  });
  final bool playlist;
  final bool global;
  final String destination;
  final String folder;
  final String? playlistTitle;
  final ConflictChoice decision;
  final bool keep;

  @override
  State<WorkspaceDestinationDialog> createState() =>
      _WorkspaceDestinationDialogState();
}

class _WorkspaceDestinationDialogState
    extends State<WorkspaceDestinationDialog> {
  late final _path = TextEditingController(text: widget.destination);
  late var _folder = widget.folder;
  late var _decision = widget.decision;
  late var _keep = widget.keep;
  String? _message;

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final path = await const MethodChannel(
        'mediaflow/windows_paths',
      ).invokeMethod<String>('pickDirectory');
      if (mounted && path != null) _path.text = path;
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Informe a pasta de destino no campo de texto.',
        );
      }
    }
  }

  void _save() {
    final destination = _path.text.trim();
    try {
      if (destination.isNotEmpty) {
        WindowsPath.parse(destination, localOnly: true);
      }
      Navigator.pop(context, (
        destination: destination,
        folder: _folder.trim(),
        decision: _decision,
        keep: _keep,
      ));
    } on FormatException {
      setState(
        () => _message = 'Informe uma pasta Windows absoluta em unidade local.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.playlist
          ? 'Pasta da playlist'
          : widget.global
          ? 'Destino global'
          : 'Destino do item',
    ),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _path,
              decoration: InputDecoration(
                labelText: 'Pasta de destino',
                hintText: widget.global ? null : 'Usar destino herdado',
                suffixIcon: IconButton(
                  tooltip: 'Escolher pasta',
                  onPressed: _pick,
                  icon: const Icon(Icons.folder_open_outlined),
                ),
              ),
            ),
            if (widget.playlist) ...[
              const SizedBox(height: 8),
              TextFormField(
                initialValue: _folder,
                onChanged: (value) => _folder = value,
                decoration: InputDecoration(
                  labelText: 'Nome alternativo da subpasta',
                  hintText: widget.playlistTitle,
                ),
              ),
              DropdownButtonFormField<ConflictChoice>(
                initialValue: _decision,
                decoration: const InputDecoration(
                  labelText: 'Conflito de pasta',
                ),
                items: const [
                  DropdownMenuItem(
                    value: ConflictChoice.none,
                    child: Text('Revisar conflitos'),
                  ),
                  DropdownMenuItem(
                    value: ConflictChoice.replace,
                    child: Text('Compartilhar pasta com outra playlist'),
                  ),
                  DropdownMenuItem(
                    value: ConflictChoice.ignore,
                    child: Text('Ignorar esta playlist'),
                  ),
                ],
                onChanged: (value) => _decision = value ?? ConflictChoice.none,
              ),
            ],
            if (widget.global)
              CheckboxListTile(
                value: _keep,
                onChanged: (value) => setState(() => _keep = value == true),
                title: const Text('Manter os arquivos de origem no staging'),
              ),
            if (_message != null) Text(_message!),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Voltar'),
      ),
      FilledButton(onPressed: _save, child: const Text('Salvar destino')),
    ],
  );
}
