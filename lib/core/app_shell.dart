import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/settings/appearance_preference.dart';
import '../features/downloads/downloads_page.dart';
import '../features/home/home_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/appearance_controller.dart';
import '../widgets/brand_mark.dart';
import 'app_theme.dart';
import 'database_startup.dart';
import 'desktop_platform.dart';
import 'desktop_preferences.dart';
import 'desktop_session.dart';

enum _Section {
  home('Início', Icons.home_outlined, Icons.home_rounded),
  downloads(
    'Downloads',
    Icons.file_download_outlined,
    Icons.file_download_rounded,
  ),
  settings('Configurações', Icons.settings_outlined, Icons.settings_rounded);

  const _Section(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({this.firstRun = false, super.key});

  final bool firstRun;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  var _section = _Section.home;
  var _railExpanded = false;
  var _setupOffered = false;
  var _setupOpen = false;
  final _shellFocus = FocusNode(debugLabel: 'Atalhos da área de trabalho');
  final _linkFocus = FocusNode(debugLabel: 'Link do YouTube');
  final _homeSearch = FocusNode(debugLabel: 'Pesquisa da área de trabalho');
  final _librarySearch = FocusNode(debugLabel: 'Pesquisa da biblioteca');

  void _select(int index) {
    setState(() => _section = _Section.values[index]);
    if (_shellFocus.context != null) _shellFocus.requestFocus();
  }

  void _finishSetup({required bool openHome}) {
    setState(() {
      _setupOpen = false;
      if (openHome) _section = _Section.home;
    });
    if (openHome) _focus(_linkFocus);
  }

  @override
  void dispose() {
    _shellFocus.dispose();
    _linkFocus.dispose();
    _homeSearch.dispose();
    _librarySearch.dispose();
    super.dispose();
  }

  void _focus(FocusNode target) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && target.context != null) target.requestFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final database = ref.watch(desktopSessionEnabledProvider)
        ? ref.watch(databaseStartupProvider).asData?.value
        : null;
    final desktop = database != null && database.problem == null;
    if (widget.firstRun && desktop && !_setupOffered) {
      _setupOffered = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _section = _Section.settings;
          _setupOpen = true;
        });
      });
    }
    final layout = LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final expanded =
            _railExpanded &&
            width >= 820 &&
            MediaQuery.textScalerOf(context).scale(16) < 24;
        final page = Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: _section != _Section.home,
              child: ExcludeFocus(
                excluding: _section != _Section.home,
                child: TickerMode(
                  enabled: _section == _Section.home,
                  child: HomePage(
                    linkFocus: _linkFocus,
                    searchFocus: _homeSearch,
                  ),
                ),
              ),
            ),
            if (_section != _Section.home)
              _SectionContent(
                key: ValueKey(_section),
                section: _section,
                page: _section == _Section.downloads
                    ? DownloadsPage(searchFocus: _librarySearch)
                    : SettingsPage(
                        onFinishSetup: _setupOpen ? _finishSetup : null,
                      ),
              ),
          ],
        );

        if (width < 600) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('MediaFlow'),
              actions: [
                if (desktop) const _DesktopTrayAction(compact: true),
                const _ThemeControl(),
              ],
            ),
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
                minWidth: 68,
                minExtendedWidth: 190,
                scrollable: true,
                trailingAtBottom: true,
                labelType: NavigationRailLabelType.none,
                selectedIndex: _section.index,
                onDestinationSelected: _select,
                backgroundColor: Theme.of(
                  context,
                ).colorScheme.surfaceContainerLowest,
                leading: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: BrandMark(size: 34),
                ),
                trailing: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: IconButton(
                    tooltip: expanded
                        ? 'Recolher navegação'
                        : 'Expandir navegação',
                    onPressed: () =>
                        setState(() => _railExpanded = !_railExpanded),
                    icon: const Icon(Icons.menu),
                  ),
                ),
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
              Expanded(
                child: Column(
                  children: [
                    _TopBar(desktop: desktop),
                    Expanded(child: page),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!desktop) return layout;
    return DesktopSession(
      openDownloads: () => _select(_Section.downloads.index),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyL, control: true): () {
            if (ModalRoute.of(context)?.isCurrent != true) return;
            if (_section != _Section.home) _select(_Section.home.index);
            _focus(_linkFocus);
          },
          if (_section != _Section.settings)
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
                _focus(
                  _section == _Section.downloads ? _librarySearch : _homeSearch,
                ),
        },
        child: Focus(focusNode: _shellFocus, autofocus: true, child: layout),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      text: 'Media',
                      children: [
                        TextSpan(
                          text: 'Flow',
                          style: TextStyle(
                            color: theme.brightness == Brightness.dark
                                ? AppTheme.flow
                                : theme.colorScheme.secondary,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Sua mídia, do seu jeito.',
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (desktop) const _DesktopTrayAction(),
            const _ThemeControl(),
          ],
        ),
      ),
    );
  }
}

class _DesktopTrayAction extends ConsumerWidget {
  const _DesktopTrayAction({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> hide() async {
      final hidden = await ref.read(desktopPlatformProvider).send('hide');
      if (!hidden && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('A bandeja do Windows está indisponível.'),
          ),
        );
      }
    }

    return compact
        ? IconButton(
            tooltip: 'Minimizar para a bandeja',
            onPressed: hide,
            icon: const Icon(Icons.vertical_align_bottom),
          )
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.onSurface,
            ),
            onPressed: hide,
            icon: const Icon(Icons.vertical_align_bottom, size: 18),
            label: const Text('Bandeja'),
          );
  }
}

class _ThemeControl extends ConsumerWidget {
  const _ThemeControl();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(appearanceProvider).asData?.value;
    final preference = state?.preference ?? AppearancePreference.system;
    return PopupMenuButton<AppearancePreference>(
      tooltip: 'Tema',
      enabled: state != null && !state.saving,
      icon: Icon(switch (preference) {
        AppearancePreference.system => Icons.monitor_outlined,
        AppearancePreference.light => Icons.light_mode_outlined,
        AppearancePreference.dark => Icons.dark_mode_outlined,
      }),
      initialValue: preference,
      onSelected: (preference) async {
        try {
          await ref.read(appearanceProvider.notifier).save(preference);
        } catch (_) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Não foi possível salvar o tema.')),
          );
        }
      },
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: AppearancePreference.system,
          child: Text('Sistema'),
        ),
        PopupMenuItem(value: AppearancePreference.light, child: Text('Claro')),
        PopupMenuItem(value: AppearancePreference.dark, child: Text('Escuro')),
      ],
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
  const _SectionContent({super.key, required this.section, required this.page});

  final _Section section;
  final Widget page;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final margin = size.width < 600 || size.height < 620 ? 12.0 : 24.0;
    final title = Semantics(
      headingLevel: 1,
      child: Text(
        section.label,
        style: Theme.of(context).textTheme.headlineMedium,
      ),
    );
    if (section != _Section.settings) {
      return Padding(
        padding: EdgeInsets.all(margin),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            title,
            const SizedBox(height: 8),
            Expanded(child: page),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(margin, margin, margin, 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [title, const SizedBox(height: 24), page],
          ),
        ),
      ),
    );
  }
}
