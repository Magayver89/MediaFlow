import 'package:flutter/material.dart';

import '../../widgets/upcoming_panel.dart';

class PlaylistsPage extends StatelessWidget {
  const PlaylistsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const UpcomingPanel(
      icon: Icons.playlist_play_rounded,
      title: 'Consulta de playlists',
      description:
          'A consulta e a seleção de itens de playlists estarão disponíveis em uma próxima etapa.',
    );
  }
}
