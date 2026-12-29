/// The page frame shared by every screen: a toolbar with round floating
/// buttons, a large left-aligned title that scrolls up into it, content
/// centered on wide screens, optional pull-to-refresh, and an optional docked
/// bottom bar or FAB.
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
              condensed: KeyboardScope.isOpen(context),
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
      final content = body;
      // At large text sizes with the keyboard up, the bar can be taller than
      // the screen, so it scrolls and leaves the toolbar and a row visible.
      body = LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            Expanded(child: content),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.min(
                  constraints.maxHeight,
                  math.max(96, constraints.maxHeight - 128),
                ),
              ),
              child: SingleChildScrollView(
                reverse: true,
                child: SafeArea(top: false, child: bar),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      floatingActionButton: floatingActionButton,
      body: SafeArea(bottom: false, child: body),
    );
  }
}

/// Lets pages inside the shell show a menu button that opens its drawer. The
/// shell leaves [open] null while its side rail is showing.
class ShellMenu extends InheritedWidget {
  const ShellMenu({super.key, required this.open, required super.child});

  final VoidCallback? open;

  static VoidCallback? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellMenu>()?.open;

  @override
  bool updateShouldNotify(ShellMenu oldWidget) =>
      (open == null) != (oldWidget.open == null);
}

/// Floating round or capsule-shaped surface behind header buttons.
class HeaderCapsule extends StatelessWidget {
  const HeaderCapsule({super.key, required this.children});

  /// Plain [IconButton]s or a [PopupMenuButton].
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: AppSurfaces.of(context).card,
      elevation: 1,
      shadowColor: scheme.shadow.withValues(alpha: 0.25),
      shape: StadiumBorder(
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

/// The round button at the start of a header: back on pushed routes, the menu
/// inside the phone shell, nothing beside the side rail.
class HeaderLeading extends StatelessWidget {
  const HeaderLeading({super.key, this.onBack});

  /// Shows a back button that calls this whatever the route.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final back =
        onBack ??
        (ModalRoute.canPopOf(context) ?? false
            ? () => Navigator.maybePop(context)
            : null);
    final menu = ShellMenu.of(context);
    if (back == null && menu == null) return const SizedBox(width: 12);
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 12),
      child: HeaderCapsule(
        children: [
          if (back != null)
            BackButton(onPressed: back)
          else
            IconButton(
              tooltip: 'Menu',
              icon: const Icon(Icons.notes),
              onPressed: menu,
            ),
        ],
      ),
    );
  }
}

/// Pinned sliver header. The toolbar with the buttons stays; the large title
/// under it scrolls away and a small one takes its place in the toolbar.
/// Desktop windows and landscape phones have no height to spare, so they only
/// get the toolbar. In a [NestedScrollView] it has to be the only header,
/// inside a [SliverOverlapAbsorber].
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
  /// are further actions. They share one capsule.
  final List<Widget> actions;

  /// Shows a back button that calls this. Pushed routes get a back button
  /// without it.
  final VoidCallback? onBack;

  /// Shows only the toolbar whatever the window size.
  final bool condensed;

  /// Sub-tabs pinned below the toolbar.
  final TabBar? tabs;

  static const _minExpandedWindow = 600.0;
  static const _side = 24.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final size = MediaQuery.sizeOf(context);
    final toolbar = math.max(64.0, scaler.scale(20) * 1.4 + 16);
    final condensed =
        this.condensed ||
        Breakpoints.isDesktop(context) ||
        size.height < _minExpandedWindow;

    // The sliver needs its height up front, so the title is measured.
    double heightOf(String text, TextStyle? style, int maxLines) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: maxLines,
        ellipsis: '…',
      )..layout(maxWidth: size.width - _side * 2);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final expanded = condensed
        ? 0.0
        : heightOf(title, theme.textTheme.displaySmall, 2) +
              (subtitle == null
                  ? 0
                  : heightOf(subtitle!, theme.textTheme.bodyMedium, 1)) +
              16;
    return SliverPersistentHeader(
      pinned: true,
      delegate: _HeaderDelegate(
        title: title,
        subtitle: subtitle,
        actions: actions,
        onBack: onBack,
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
    final background = AppSurfaces.of(context).background;
    final collapsed = expanded == 0
        ? 1.0
        : (shrinkOffset / expanded).clamp(0.0, 1.0);
    // The small title only appears once the large one is nearly gone.
    final small = (collapsed * 3 - 2).clamp(0.0, 1.0);

    return Material(
      color: background,
      child: ClipRect(
        child: Stack(
          children: [
            if (collapsed < 1)
              Positioned(
                left: CollapsingHeader._side,
                right: CollapsingHeader._side,
                top: toolbar - shrinkOffset,
                height: expanded,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.displaySmall,
                        ),
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: toolbar,
              child: ColoredBox(
                color: background,
                child: LayoutBuilder(
                  builder: (context, constraints) => Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 12 + pageGutter(constraints.maxWidth),
                    ),
                    child: Row(
                      children: [
                        HeaderLeading(onBack: onBack),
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
                        if (actions.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          HeaderCapsule(children: actions),
                        ],
                      ],
                    ),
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
                child: ColoredBox(
                  color: background,
                  child: ContentWidth(child: tabs!),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
