import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/push_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/layout.dart';
import 'router.dart';
import 'theme.dart';

/// Shows snackbars from outside the widget tree, such as backend errors that
/// no screen awaited.
final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keeps this phone's push registration in step with the settings.
    ref.listen(pushProvider, (_, _) {});
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));
    return MaterialApp.router(
      title: 'Agent Dashboard',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootMessengerKey,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: themeMode,
      scrollBehavior: const _AppScrollBehavior(),
      builder: (context, child) =>
          KeyboardScope(child: _centerDesktopDialogs(context, child)),
      routerConfig: ref.watch(routerProvider),
    );
  }
}

/// The theme docks dialogs at the bottom for the thumb, which makes no sense
/// with a mouse.
Widget _centerDesktopDialogs(BuildContext context, Widget? child) {
  final theme = Theme.of(context);
  if (!Breakpoints.isDesktop(context)) return child!;
  return Theme(
    data: theme.copyWith(
      dialogTheme: theme.dialogTheme.copyWith(alignment: Alignment.center),
    ),
    child: child!,
  );
}

/// Lets a mouse drag scroll lists too, so horizontal chip rows and carousels
/// work in a desktop browser without a trackpad.
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}
