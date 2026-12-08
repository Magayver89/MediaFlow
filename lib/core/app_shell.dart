import 'package:flutter/material.dart';

import '../features/downloads/downloads_page.dart';
import '../features/history/history_page.dart';
import '../features/home/home_page.dart';
import '../features/playlists/playlists_page.dart';
import '../features/settings/settings_page.dart';
import '../widgets/brand_mark.dart';

enum _Section {
  home('Início', Icons.home_outlined, Icons.home_rounded, HomePage()),
  playlists(
    'Playlists',
    Icons.playlist_play_outlined,
    Icons.playlist_play_rounded,
    PlaylistsPage(),
  ),
  downloads(
    'Downloads',
    Icons.file_download_outlined,
    Icons.file_download_rounded,
    DownloadsPage(),
  ),
  history(
    'Histórico',
    Icons.history_outlined,
    Icons.history_rounded,
    HistoryPage(),
  ),
  settings(
    'Configurações',
    Icons.settings_outlined,
    Icons.settings_rounded,
    SettingsPage(),
  );

  const _Section(this.label, this.icon, this.selectedIcon, this.page);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final Widget page;
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  var _section = _Section.home;

  void _select(int index) => setState(() => _section = _Section.values[index]);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final expanded =
            width >= 960 && MediaQuery.textScalerOf(context).scale(16) < 24;
        final page = _SectionContent(
          key: ValueKey(_section),
          section: _section,
        );

        if (width < 600) {
          return Scaffold(
            appBar: AppBar(title: const Text('MediaFlow')),
            drawer: Drawer(
              semanticLabel: 'Navegação principal',
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  for (final section in _Section.values)
                    ListTile(
                      selected: section == _section,
                      selectedTileColor: Theme.of(
                        context,
                      ).colorScheme.secondaryContainer,
                      shape: const StadiumBorder(),
                      leading: Icon(
                        section == _section
                            ? section.selectedIcon
                            : section.icon,
                      ),
                      title: Text(section.label),
                      onTap: () {
                        Navigator.of(context).pop();
                        _select(section.index);
                      },
                    ),
                ],
              ),
            ),
            body: page,
          );
        }

        return Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              NavigationRail(
                extended: expanded,
                minWidth: 80,
                minExtendedWidth: 240,
                scrollable: true,
                labelType: NavigationRailLabelType.none,
                selectedIndex: _section.index,
                onDestinationSelected: _select,
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerLowest,
                leading: _RailBrand(expanded: expanded),
                destinations: [
                  for (final section in _Section.values)
                    NavigationRailDestination(
                      icon: _RailIcon(section: section, expanded: expanded),
                      selectedIcon: _RailIcon(
                        section: section,
                        expanded: expanded,
                        selected: true,
                      ),
                      label: Text(section.label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: page),
            ],
          ),
        );
      },
    );
  }
}

class _RailBrand extends StatelessWidget {
  const _RailBrand({required this.expanded});

  final bool expanded;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        expanded ? 20 : 0,
        20,
        expanded ? 20 : 0,
        24,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BrandMark(size: 40),
          if (expanded) ...[
            const SizedBox(width: 10),
            Text(
              'MediaFlow',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ],
      ),
    );
  }
}

class _RailIcon extends StatelessWidget {
  const _RailIcon({
    required this.section,
    required this.expanded,
    this.selected = false,
  });

  final _Section section;
  final bool expanded;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(selected ? section.selectedIcon : section.icon);
    return expanded
        ? icon
        : Tooltip(
            message: section.label,
            excludeFromSemantics: true,
            child: icon,
          );
  }
}

class _SectionContent extends StatelessWidget {
  const _SectionContent({super.key, required this.section});

  final _Section section;

  @override
  Widget build(BuildContext context) {
    final margin = MediaQuery.sizeOf(context).width < 600 ? 20.0 : 40.0;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(margin, margin, margin, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                headingLevel: 1,
                child: Text(
                  section.label,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
              const SizedBox(height: 24),
              section.page,
            ],
          ),
        ),
      ),
    );
  }
}
