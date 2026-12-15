import 'package:flutter/material.dart';

import '../catalog/catalog_panel.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key, this.linkFocus, this.searchFocus});

  final FocusNode? linkFocus;
  final FocusNode? searchFocus;

  @override
  Widget build(BuildContext context) =>
      CatalogPanel(linkFocus: linkFocus, searchFocus: searchFocus);
}
