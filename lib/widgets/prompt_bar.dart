/// Building blocks for the assistant-style screens: the floating prompt bars,
/// the large greeting and Enter-to-submit for prompt fields.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';

/// The app's mark: a spark in the accent color.
class AiOrb extends StatelessWidget {
  const AiOrb({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Icon(
      Icons.auto_awesome,
      size: size,
      color: Theme.of(context).colorScheme.primary,
    ),
  );
}

/// Rounded card surface for prompt inputs that floats on a soft shadow.
/// Tappable when [onTap] is given.
class PromptBarFrame extends StatelessWidget {
  const PromptBarFrame({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.fromLTRB(12, 6, 6, 6),
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(Radius.circular(26)),
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
    );
    return Material(
      elevation: 2,
      shadowColor: scheme.shadow.withValues(alpha: 0.3),
      color: AppSurfaces.of(context).card,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: shape,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// Whether plain Enter submits a multi-line prompt. Only with a desktop OS; on
/// the web this reports the browser's OS, so phone browsers keep Enter as a
/// newline like the native app.
bool get enterSubmitsPrompt => switch (defaultTargetPlatform) {
  TargetPlatform.windows ||
  TargetPlatform.macOS ||
  TargetPlatform.linux => true,
  _ => false,
};

/// Key handler for a multi-line prompt field's [FocusNode]. It claims plain
/// Enter before the platform text input sees it, so no newline is inserted,
/// and calls [onSubmit]. Shift+Enter and Enter that confirms an IME
/// composition are left alone.
FocusOnKeyEventCallback submitOnEnter(
  TextEditingController controller,
  VoidCallback onSubmit,
) {
  return (node, event) {
    if (!enterSubmitsPrompt) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed ||
        controller.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) onSubmit();
    return KeyEventResult.handled;
  };
}

/// Large greeting that opens an assistant-style screen.
class PromptGreeting extends StatelessWidget {
  const PromptGreeting(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      header: true,
      child: Text(
        text,
        style: theme.textTheme.headlineMedium?.copyWith(
          color: scheme.onSurface,
        ),
      ),
    );
  }
}
