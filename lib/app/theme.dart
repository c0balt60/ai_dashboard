/// Light and dark One UI themes on top of Material 3, the [StatusColors]
/// palette used by every status indicator, and the [AppSurfaces] page and
/// block colors.
library;

import 'package:flutter/material.dart';

const _blue = Color(0xFF006BD6);

/// Corner radius of the rounded blocks that group rows.
const blockRadius = 26.0;

@immutable
class StatusColors extends ThemeExtension<StatusColors> {
  const StatusColors({
    required this.running,
    required this.waiting,
    required this.completed,
    required this.failed,
    required this.idle,
  });

  final Color running;
  final Color waiting;
  final Color completed;
  final Color failed;
  final Color idle;

  static const light = StatusColors(
    running: Color(0xFF1E6FE8),
    waiting: Color(0xFF8A5300),
    completed: Color(0xFF17753A),
    failed: Color(0xFFD93025),
    idle: Color(0xFF6B7280),
  );

  static const dark = StatusColors(
    running: Color(0xFF7CB2FF),
    waiting: Color(0xFFFFC266),
    completed: Color(0xFF6DD58C),
    failed: Color(0xFFFF8A80),
    idle: Color(0xFF9CA3AF),
  );

  static StatusColors of(BuildContext context) =>
      Theme.of(context).extension<StatusColors>() ?? light;

  @override
  StatusColors copyWith({
    Color? running,
    Color? waiting,
    Color? completed,
    Color? failed,
    Color? idle,
  }) {
    return StatusColors(
      running: running ?? this.running,
      waiting: waiting ?? this.waiting,
      completed: completed ?? this.completed,
      failed: failed ?? this.failed,
      idle: idle ?? this.idle,
    );
  }

  @override
  StatusColors lerp(StatusColors? other, double t) {
    if (other == null) return this;
    return StatusColors(
      running: Color.lerp(running, other.running, t)!,
      waiting: Color.lerp(waiting, other.waiting, t)!,
      completed: Color.lerp(completed, other.completed, t)!,
      failed: Color.lerp(failed, other.failed, t)!,
      idle: Color.lerp(idle, other.idle, t)!,
    );
  }
}

/// The flat page background and the color of the rounded blocks on it. Blocks
/// have no borders, so the two must contrast in both brightnesses.
@immutable
class AppSurfaces extends ThemeExtension<AppSurfaces> {
  const AppSurfaces({required this.background, required this.card});

  factory AppSurfaces.fromScheme(ColorScheme scheme) => AppSurfaces(
    background: scheme.surface,
    card: scheme.brightness == Brightness.dark
        ? scheme.surfaceContainer
        : scheme.surfaceContainerLowest,
  );

  final Color background;
  final Color card;

  static AppSurfaces of(BuildContext context) =>
      Theme.of(context).extension<AppSurfaces>() ??
      AppSurfaces.fromScheme(Theme.of(context).colorScheme);

  /// A soft wash of [accent] over the card color, for blocks that should
  /// stand out such as warnings.
  Color tint(Color accent, Brightness brightness) => Color.alphaBlend(
    accent.withValues(alpha: brightness == Brightness.dark ? 0.2 : 0.1),
    card,
  );

  @override
  AppSurfaces copyWith({Color? background, Color? card}) => AppSurfaces(
    background: background ?? this.background,
    card: card ?? this.card,
  );

  @override
  AppSurfaces lerp(AppSurfaces? other, double t) {
    if (other == null) return this;
    return AppSurfaces(
      background: Color.lerp(background, other.background, t)!,
      card: Color.lerp(card, other.card, t)!,
    );
  }
}

/// Samsung blue on neutral grays (pure black at night). The light blue is a
/// shade darker than Samsung's so it passes AA as text and behind white text.
ColorScheme _colorScheme(Brightness brightness) {
  final base = ColorScheme.fromSeed(seedColor: _blue, brightness: brightness);
  return switch (brightness) {
    Brightness.light => base.copyWith(
      primary: _blue,
      onPrimary: Colors.white,
      primaryContainer: const Color(0xFFDCE9FB),
      onPrimaryContainer: const Color(0xFF00315F),
      secondaryContainer: const Color(0xFFE6E6E9),
      onSecondaryContainer: const Color(0xFF1B1B1D),
      surface: const Color(0xFFF4F4F6),
      onSurface: const Color(0xFF121214),
      onSurfaceVariant: const Color(0xFF5F5F64),
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: const Color(0xFFFAFAFB),
      surfaceContainer: const Color(0xFFF0F0F2),
      surfaceContainerHigh: const Color(0xFFEBEBEE),
      surfaceContainerHighest: const Color(0xFFE2E2E6),
      outline: const Color(0xFF85858A),
      outlineVariant: const Color(0xFFD6D6DA),
      inverseSurface: const Color(0xFF2B2B2E),
      onInverseSurface: const Color(0xFFF6F6F8),
    ),
    Brightness.dark => base.copyWith(
      primary: const Color(0xFF5FA4FF),
      onPrimary: Colors.black,
      primaryContainer: const Color(0xFF0B3A73),
      onPrimaryContainer: const Color(0xFFD9E8FF),
      secondaryContainer: const Color(0xFF38383C),
      onSecondaryContainer: const Color(0xFFF2F2F4),
      surface: Colors.black,
      onSurface: const Color(0xFFF7F7F9),
      onSurfaceVariant: const Color(0xFFABABB0),
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF111113),
      surfaceContainer: const Color(0xFF1B1B1D),
      surfaceContainerHigh: const Color(0xFF29292C),
      surfaceContainerHighest: const Color(0xFF353539),
      outline: const Color(0xFF7D7D83),
      outlineVariant: const Color(0xFF3B3B3F),
      inverseSurface: const Color(0xFFEDEDF0),
      onInverseSurface: const Color(0xFF1B1B1D),
    ),
  };
}

ThemeData buildTheme(Brightness brightness) {
  final scheme = _colorScheme(brightness);
  final surfaces = AppSurfaces.fromScheme(scheme);
  final base = ThemeData(colorScheme: scheme, brightness: brightness);
  final text = base.textTheme.copyWith(
    headlineMedium: base.textTheme.headlineMedium?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: -0.5,
    ),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
    ),
    titleLarge: base.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    titleMedium: base.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w600,
    ),
    titleSmall: base.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );
  WidgetStateProperty<T> selected<T>(T on, T off) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? on : off,
      );

  return ThemeData(
    colorScheme: scheme,
    textTheme: text,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    scaffoldBackgroundColor: surfaces.background,
    extensions: [
      brightness == Brightness.dark ? StatusColors.dark : StatusColors.light,
      surfaces,
    ],
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: surfaces.background,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: surfaces.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(blockRadius),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    chipTheme: ChipThemeData(
      showCheckmark: false,
      shape: const StadiumBorder(),
      // The outline keeps unselected chips visible on card-colored sheets.
      side: WidgetStateBorderSide.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? BorderSide.none
            : BorderSide(color: scheme.outlineVariant),
      ),
      color: selected(scheme.inverseSurface, surfaces.card),
      labelStyle: text.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onInverseSurface
              : scheme.onSurfaceVariant,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.transparent,
      indicatorColor: scheme.secondaryContainer,
      selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
      unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      selectedLabelTextStyle: text.labelLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      unselectedLabelTextStyle: text.labelLarge?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.label,
      indicator: UnderlineTabIndicator(
        borderRadius: BorderRadius.circular(3),
        borderSide: BorderSide(width: 3, color: scheme.onSurface),
      ),
      labelColor: scheme.onSurface,
      unselectedLabelColor: scheme.onSurfaceVariant,
      labelStyle: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      unselectedLabelStyle: text.titleMedium?.copyWith(
        fontWeight: FontWeight.w500,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 3,
      focusElevation: 3,
      hoverElevation: 4,
      highlightElevation: 3,
      shape: const StadiumBorder(),
      extendedTextStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      showDragHandle: true,
      backgroundColor: surfaces.card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    // At the bottom within thumb reach and full width on phones. App centers
    // dialogs again on desktop windows.
    dialogTheme: DialogThemeData(
      backgroundColor: surfaces.card,
      surfaceTintColor: Colors.transparent,
      alignment: Alignment.bottomCenter,
      insetPadding: const EdgeInsets.all(12),
      constraints: const BoxConstraints(minWidth: 480, maxWidth: 480),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: surfaces.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      position: PopupMenuPosition.under,
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(surfaces.card),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: MenuItemButton.styleFrom(
        minimumSize: const Size(200, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant.withValues(alpha: 0.5),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 20),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: selected(scheme.primary, scheme.outline),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
  );
}
