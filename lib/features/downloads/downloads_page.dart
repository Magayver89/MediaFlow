import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../catalog/catalog_providers.dart';

class DownloadsPage extends ConsumerWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plans = ref.watch(queuedPlansProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Fila de downloads',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const Text('A execução das tarefas será disponibilizada na P04.'),
        const SizedBox(height: 12),
        plans.when(
          loading: () => const LinearProgressIndicator(),
          error: (_, _) =>
              const Text('Não foi possível consultar as tarefas registradas.'),
          data: (items) => items.isEmpty
              ? const Text('Nenhuma tarefa registrada.')
              : SizedBox(
                  height: (items.length * 68.0).clamp(84.0, 480.0),
                  child: ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final plan = items[index];
                      return ListTile(
                        leading: const Icon(Icons.schedule),
                        title: Text(plan.title),
                        subtitle: Text(plan.plannedFile?.value ?? 'Registrada'),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
