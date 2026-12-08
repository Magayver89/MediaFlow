import 'package:flutter/material.dart';

import '../../widgets/upcoming_panel.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const UpcomingPanel(
      icon: Icons.history_rounded,
      title: 'Histórico de atividades',
      description:
          'A consulta de downloads e conversões concluídos estará disponível em uma próxima etapa.',
    );
  }
}
