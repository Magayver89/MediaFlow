import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/windows_path.dart';
import '../../domain/catalog/planning.dart';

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
  PlannedItem? plan, {
  bool? allowReplace,
}) {
  var name = previous?.name ?? '';
  return showDialog<PathDecision>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Decisão de conflito'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (plan?.file case final file?) SelectableText(file.value),
            if (plan?.notice case final notice?) Text(notice),
            TextFormField(
              initialValue: name,
              decoration: const InputDecoration(
                labelText: 'Nome alternativo sem a extensão',
              ),
              onChanged: (value) => name = value,
            ),
          ],
        ),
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
        if (allowReplace ??
            (plan?.state == PlanState.conflict ||
                plan?.state == PlanState.unknown))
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

Future<Map<int, PathDecision>?> resolveWorkspaceConflicts(
  BuildContext context,
  List<PlannedItem> conflicts, {
  required bool eligible,
}) {
  final decisions = <int, PathDecision>{};
  return showDialog<Map<int, PathDecision>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Conflitos na seleção'),
        content: SizedBox(
          width: 620,
          height: 260,
          child: ListView.builder(
            itemCount: conflicts.length,
            itemBuilder: (context, index) {
              final plan = conflicts[index];
              final id = plan.item.position;
              return ListTile(
                title: Text(plan.item.video.title ?? 'Título desconhecido'),
                subtitle: Text(
                  [
                    ?plan.file?.value,
                    ?plan.notice,
                    if (decisions[id] case final choice?)
                      switch (choice.choice) {
                        ConflictChoice.replace =>
                          'Substituição autorizada para o arquivo exibido',
                        ConflictChoice.rename => 'Novo nome: ${choice.name}',
                        ConflictChoice.ignore => 'Ignorado',
                        ConflictChoice.none => '',
                      },
                  ].join(' · '),
                ),
                trailing: TextButton(
                  onPressed: () async {
                    final decision = await showPathDecision(
                      context,
                      decisions[id],
                      plan,
                      allowReplace: plan.replacementStamp != null,
                    );
                    if (!context.mounted || decision == null) return;
                    update(() {
                      if (decision.choice == ConflictChoice.none) {
                        decisions.remove(id);
                      } else {
                        decisions[id] = decision;
                      }
                    });
                  },
                  child: const Text('Resolver'),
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
            onPressed: eligible || decisions.isNotEmpty
                ? () => Navigator.pop(
                    context,
                    Map<int, PathDecision>.of(decisions),
                  )
                : null,
            child: const Text('Iniciar itens elegíveis'),
          ),
        ],
      ),
    ),
  );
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
