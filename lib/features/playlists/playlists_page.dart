import 'package:flutter/material.dart';

import '../catalog/catalog_panel.dart';

class PlaylistsPage extends StatelessWidget {
  const PlaylistsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const CatalogPanel(preferPlaylist: true);
  }
}
