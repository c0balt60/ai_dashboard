import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/models/models.dart';
import '../providers/backend_providers.dart';
import '../widgets/layout.dart';
import '../widgets/prompt_bar.dart';
import 'theme.dart';

/// Shell hosting the top-level destinations: One UI's text-only tabs at the
/// bottom on phones and a side rail on wide screens such as a desktop browser.
/// Settings is in the rail but not among the tabs: on phones it opens from the
/// dashboard's More menu and covers the tab bar.
class ShellScaffold extends ConsumerWidget {
  const ShellScaffold({super.key, required this.shell});

  final StatefulNavigationShell shell;

  static const _destinations = [
    (Icons.dashboard_outlined, Icons.dashboard, 'Dashboard'),
    (Icons.folder_outlined, Icons.folder, 'Projects'),
    (Icons.smart_toy_outlined, Icons.smart_toy, 'Agents'),
    (Icons.checklist_outlined, Icons.checklist, 'Tasks'),
    (Icons.settings_outlined, Icons.settings, 'Settings'),
  ];
  static const _agentsIndex = 2;
  static const _settingsIndex = 4;

  // Re-tapping the current tab pops it back to its root.
  void _select(int index) =>
      shell.goBranch(index, initialLocation: index == shell.currentIndex);

  // Back on another tab's root goes to the dashboard first; only the
  // dashboard lets it close the app. Pages pushed in a tab still pop first,
  // since go_router asks the tab's own navigator before this one.
  @override
  Widget build(BuildContext context, WidgetRef ref) => PopScope(
    canPop: shell.currentIndex == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) shell.goBranch(0);
    },
    child: _buildShell(context, ref),
  );

  Widget _buildShell(BuildContext context, WidgetRef ref) {
    final failedAgents =
        ref
            .watch(agentsProvider)
            .value
            ?.where((a) => a.status == AgentStatus.failed)
            .length ??
        0;

    if (!Breakpoints.isDesktop(context)) {
      return Scaffold(
        body: shell,
        bottomNavigationBar: shell.currentIndex == _settingsIndex
            ? null
            : TextTabBar(
                labels: [
                  for (final (_, _, label) in _destinations.take(
                    _settingsIndex,
                  ))
                    label,
                ],
                failures: {_agentsIndex: failedAgents},
                selected: shell.currentIndex,
                onSelected: _select,
              ),
      );
    }

    Widget icon(int index, {required bool selected}) {
      final (outlined, filled, _) = _destinations[index];
      return Badge.count(
        count: failedAgents,
        isLabelVisible: index == _agentsIndex && failedAgents > 0,
        child: Icon(selected ? filled : outlined),
      );
    }

    final extended = MediaQuery.sizeOf(context).width >= Breakpoints.extended;
    return Scaffold(
      body: SafeArea(
        right: false,
        child: Row(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 0, 12),
              child: Material(
                color: AppSurfaces.of(context).card,
                borderRadius: BorderRadius.circular(blockRadius),
                clipBehavior: Clip.antiAlias,
                child: NavigationRail(
                  extended: extended,
                  scrollable: true,
                  minExtendedWidth: 232,
                  selectedIndex: shell.currentIndex,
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
              ),
            ),
            Expanded(child: shell),
          ],
        ),
      ),
    );
  }
}

/// Bottom tabs without icons; the selected one is bold and underlined.
/// [failures] puts a count next to a tab's label, by tab index.
class TextTabBar extends StatelessWidget {
  const TextTabBar({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.failures = const {},
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final Map<int, int> failures;

  // Four tabs side by side leave no room for larger labels.
  static const _maxTextScale = 1.15;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: AppSurfaces.of(context).background,
      child: SafeArea(
        top: false,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: _maxTextScale,
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                for (final (i, label) in labels.indexed)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: i == selected,
                      label: [
                        label,
                        if ((failures[i] ?? 0) > 0) '${failures[i]} failed',
                        'tab ${i + 1} of ${labels.length}',
                      ].join(', '),
                      excludeSemantics: true,
                      onTap: () => onSelected(i),
                      child: InkWell(
                        onTap: () => onSelected(i),
                        customBorder: const StadiumBorder(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _label(
                              theme,
                              label,
                              selected: i == selected,
                              failures: failures[i] ?? 0,
                              scheme: scheme,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(
    ThemeData theme,
    String label, {
    required bool selected,
    required int failures,
    required ColorScheme scheme,
  }) => Row(
    children: [
      Container(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 3),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 2,
              color: selected ? scheme.onSurface : Colors.transparent,
            ),
          ),
        ),
        child: Text(
          label,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          ),
        ),
      ),
      if (failures > 0) ...[
        const SizedBox(width: 4),
        Badge.count(count: failures),
      ],
    ],
  );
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
              child: Row(
                children: [
                  const AiOrb(size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Agent Dashboard',
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
            )
          : const AiOrb(size: 28),
    );
  }
}
