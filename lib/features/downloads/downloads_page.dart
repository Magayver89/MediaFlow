import 'package:flutter/material.dart';

import '../../widgets/upcoming_panel.dart';

class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const UpcomingPanel(
      icon: Icons.file_download_outlined,
      title: 'Fila de downloads',
      description:
          'O acompanhamento de downloads e conversões estará disponível em uma próxima etapa.',
    );
  }
}
