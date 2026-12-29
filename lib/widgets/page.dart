/// The One UI page frame shared by every screen: a tall header with a centered
/// title that condenses into a toolbar on scroll, content centered on wide
/// screens, optional pull-to-refresh, and an optional docked bottom bar or FAB.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/theme.dart';
import 'layout.dart';

class AppPage extends StatelessWidget {
  const AppPage({
    super.key,
    required this.title,
    required this.slivers,
    this.subtitle,
    this.actions = const [],
    this.onBack,
    this.floatingActionButton,
    this.bottomBar,
    this.onRefresh,
  });

  final String title;
  final String? subtitle;

  /// See [CollapsingHeader.actions].
  final List<Widget> actions;

  /// See [CollapsingHeader.onBack].
  final VoidCallback? onBack;
  final List<Widget> slivers;
  final Widget? floatingActionButton;

  /// Docked below the scrolling content and above the keyboard, e.g. a prompt
  /// bar. It brings its own side padding.
  final Widget? bottomBar;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final bottomInset = bottomBar == null
        ? MediaQuery.paddingOf(context).bottom
        : 0.0;
    // Read above the Scaffold, which hides the keyboard from its body.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final clearance = floatingActionButton == null
        ? 24.0
        : 56 + MediaQuery.textScalerOf(context).scale(40);

    Widget body = LayoutBuilder(
      builder: (context, constraints) {
        final scroll = CustomScrollView(
          slivers: [
            CollapsingHeader(
              title: title,
              subtitle: subtitle,
              actions: actions,
              onBack: onBack,
              condensed: keyboardOpen,
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(
                horizontal: pageGutter(constraints.maxWidth),
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  ...slivers,
                  SliverToBoxAdapter(
                    child: SizedBox(height: clearance + bottomInset),
                  ),
                ],
              ),
            ),
          ],
        );
        return onRefresh == null
            ? scroll
            : RefreshIndicator(onRefresh: onRefresh!, child: scroll);
      },
    );
    if (bottomBar case final bar?) {
      body = Column(
        children: [
          Expanded(child: body),
          SafeArea(top: false, child: bar),
        ],
      );
    }

    return Scaffold(
      floatingActionButton: floatingActionButton,
      body: SafeArea(bottom: false, child: body),
    );
  }
}

/// Pinned sliver header. Expanded, the title is large and centered with the
/// buttons below it, closer to the thumb; scrolled, only the toolbar is left
/// with a small title. Desktop windows and landscape phones have no height
/// to spare, so they always get the toolbar. In a [NestedScrollView] it has to be the
/// only header, inside a [SliverOverlapAbsorber].
class CollapsingHeader extends StatelessWidget {
  const CollapsingHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.onBack,
    this.condensed = false,
    this.tabs,
  });

  final String title;
  final String? subtitle;

  /// At most three buttons, the last one a "More" [PopupMenuButton] when there
  /// are further actions.
  final List<Widget> actions;

  /// Shows a back button that calls this. Pushed routes get a back button
  /// without it.
  final VoidCallback? onBack;

  /// Shows only the toolbar whatever the window size.
  final bool condensed;

  /// Sub-tabs pinned below the toolbar.
  final TabBar? tabs;

  static const _minExpandedWindow = 600.0;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final height = MediaQuery.sizeOf(context).height;
    final toolbar = math.max(56.0, scaler.scale(20) * 1.4 + 16);
    final condensed =
        this.condensed ||
        Breakpoints.isDesktop(context) ||
        height < _minExpandedWindow;
    // Room for a two-line title at any text size.
    final expanded = condensed
        ? 0.0
        : math.max(
            height * 0.2,
            scaler.scale(34) * 2.5 +
                (subtitle == null ? 0 : scaler.scale(14) * 1.6) +
                16,
          );
    return SliverPersistentHeader(
      pinned: true,
      delegate: _HeaderDelegate(
        title: title,
        subtitle: subtitle,
        actions: actions,
        onBack:
            onBack ??
            (ModalRoute.canPopOf(context) ?? false
                ? () => Navigator.maybePop(context)
                : null),
        toolbar: toolbar,
        expanded: expanded,
        tabs: tabs,
      ),
    );
  }
}

class _HeaderDelegate extends SliverPersistentHeaderDelegate {
  const _HeaderDelegate({
    required this.title,
    required this.subtitle,
    required this.actions,
    required this.onBack,
    required this.toolbar,
    required this.expanded,
    required this.tabs,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final double toolbar;
  final double expanded;
  final TabBar? tabs;

  double get _tabsHeight => tabs?.preferredSize.height ?? 0;

  @override
  double get minExtent => toolbar + _tabsHeight;

  @override
  double get maxExtent => minExtent + expanded;

  // Actions are rebuilt widgets, so there is nothing cheaper to compare.
  @override
  bool shouldRebuild(_HeaderDelegate oldDelegate) => true;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final theme = Theme.of(context);
    final collapsed = expanded == 0
        ? 1.0
        : (shrinkOffset / expanded).clamp(0.0, 1.0);
    // The large title is gone before the small one appears.
    final large = (1 - collapsed * 2).clamp(0.0, 1.0);
    final small = (collapsed * 2 - 1).clamp(0.0, 1.0);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return Material(
      color: AppSurfaces.of(context).background,
      child: ClipRect(
        child: Stack(
          children: [
            if (large > 0)
              Positioned(
                left: 24,
                right: 24,
                bottom: minExtent,
                height: expanded,
                child: Opacity(
                  opacity: large,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Semantics(
                          header: true,
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.displaySmall,
                          ),
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                    ],
                  ),
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: _tabsHeight,
              height: toolbar,
              child: LayoutBuilder(
                builder: (context, constraints) => Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 8 + pageGutter(constraints.maxWidth),
                  ),
                  child: Row(
                    children: [
                      if (onBack != null) BackButton(onPressed: onBack),
                      SizedBox(width: onBack == null ? 16 : 4),
                      Expanded(
                        child: small == 0
                            ? const SizedBox.shrink()
                            : Opacity(
                                opacity: small,
                                child: Semantics(
                                  header: true,
                                  child: Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleLarge,
                                  ),
                                ),
                              ),
                      ),
                      ...actions,
                    ],
                  ),
                ),
              ),
            ),
            if (tabs != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: _tabsHeight,
                child: ContentWidth(child: tabs!),
              ),
          ],
        ),
      ),
    );
  }
}
