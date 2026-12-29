import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/backend_providers.dart';
import '../widgets/layout.dart';
import '../widgets/page.dart';
import '../widgets/prompt_bar.dart';
import '../widgets/status/status_visuals.dart';

/// Shell hosting the top-level destinations: a drawer behind each page's menu
/// button on phones and a side rail on wide screens such as a desktop browser.
class ShellScaffold extends ConsumerStatefulWidget {
  const ShellScaffold({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  ConsumerState<ShellScaffold> createState() => _ShellScaffoldState();
}

class _ShellScaffoldState extends ConsumerState<ShellScaffold> {
  static const _destinations = [
    (Icons.forum_outlined, Icons.forum, 'Sessions'),
    (Icons.folder_outlined, Icons.folder, 'Projects'),
    (Icons.checklist_outlined, Icons.checklist, 'Tasks'),
    (Icons.smart_toy_outlined, Icons.smart_toy, 'Agents'),
    (Icons.insights_outlined, Icons.insights, 'Overview'),
    (Icons.settings_outlined, Icons.settings, 'Settings'),
  ];

  final _scaffold = GlobalKey<ScaffoldState>();

  StatefulNavigationShell get _shell => widget.shell;

  // Picking the current destination pops it back to its root.
  void _select(int index) =>
      _shell.goBranch(index, initialLocation: index == _shell.currentIndex);

  // Back on another destination's root goes to the sessions first; only they
  // let it close the app. Pages pushed in a branch still pop first, since
  // go_router asks the branch's own navigator before this one. While canPop is
  // false the drawer never sees the back press, so it is closed here.
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _shell.currentIndex == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      final scaffold = _scaffold.currentState;
      if (scaffold != null && scaffold.isDrawerOpen) {
        scaffold.closeDrawer();
      } else {
        _shell.goBranch(0);
      }
    },
    child: _buildShell(context),
  );

  Widget _buildShell(BuildContext context) {
    // Keeps the tasks loaded, so opening them shows no spinner.
    ref.listen(tasksProvider, (_, _) {});
    final needsYou = ref.watch(
      sessionsProvider.select((all) => all.where((s) => s.needsYou).length),
    );

    Widget icon(int index, {required bool selected}) {
      final (outlined, filled, _) = _destinations[index];
      return Badge.count(
        count: needsYou,
        isLabelVisible: index == 0 && needsYou > 0,
        child: Icon(selected ? filled : outlined),
      );
    }

    if (!Breakpoints.isDesktop(context)) {
      return Scaffold(
        key: _scaffold,
        // An edge swipe is Android's back gesture.
        drawerEnableOpenDragGesture: false,
        drawer: _ShellDrawer(
          selected: _shell.currentIndex,
          destinations: [
            for (final (i, (_, _, label)) in _destinations.indexed)
              (icon(i, selected: i == _shell.currentIndex), label),
          ],
          onSelected: (index) {
            _scaffold.currentState?.closeDrawer();
            _select(index);
          },
        ),
        // Pages bring their own Scaffold, which resizes for the keyboard.
        resizeToAvoidBottomInset: false,
        body: ShellMenu(
          open: () {
            FocusManager.instance.primaryFocus?.unfocus();
            _scaffold.currentState?.openDrawer();
          },
          child: _shell,
        ),
      );
    }

    final extended = MediaQuery.sizeOf(context).width >= Breakpoints.extended;
    return Scaffold(
      body: SafeArea(
        right: false,
        child: Row(
          children: [
            NavigationRail(
              extended: extended,
              scrollable: true,
              minExtendedWidth: 232,
              selectedIndex: _shell.currentIndex,
              onDestinationSelected: _select,
              labelType: extended
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              groupAlignment: -1,
              leading: _RailBrand(extended: extended),
              destinations: [
                for (final (i, (_, _, label)) in _destinations.indexed)
                  NavigationRailDestination(
                    icon: icon(i, selected: false),
                    selectedIcon: icon(i, selected: true),
                    label: Text(label),
                  ),
              ],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: ShellMenu(open: null, child: _shell)),
          ],
        ),
      ),
    );
  }
}

/// The phone menu: every destination, and the PC link at the bottom.
class _ShellDrawer extends ConsumerWidget {
  const _ShellDrawer({
    required this.selected,
    required this.destinations,
    required this.onSelected,
  });

  final int selected;
  final List<(Widget, String)> destinations;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final link = ref.watch(connectionStatusProvider).value?.visual(context);

    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
                      child: Text(
                        'Agent Dashboard',
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontSize: 24,
                        ),
                      ),
                    ),
                    for (final (i, (icon, label)) in destinations.indexed)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        selected: i == selected,
                        selectedColor: scheme.onSurface,
                        selectedTileColor: scheme.surfaceContainerHigh,
                        leading: icon,
                        title: Text(label),
                        onTap: () => onSelected(i),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: Row(
                children: [
                  Icon(
                    link?.icon ?? Icons.science_outlined,
                    size: 18,
                    color: link?.color ?? scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      link == null ? 'Demo data' : 'Main PC · ${link.label}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RailBrand extends StatelessWidget {
  const _RailBrand({required this.extended});

  final bool extended;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(extended ? 20 : 0, 20, 0, 24),
      child: extended
          ? SizedBox(
              width: 192,
              child: Text(
                'Agent Dashboard',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.headlineMedium
                    ?.copyWith(fontSize: 22),
              ),
            )
          : const AiOrb(size: 28),
    );
  }
}
