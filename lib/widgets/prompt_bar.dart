/// Building blocks for the assistant-style screens: the floating prompt bars,
/// the large greeting, suggestion pills and Enter-to-submit for prompt fields.
/// Used by the dashboard, agent chat and the new-task page.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';

/// Gradient ring used as the mark for prompting agents.
class AiOrb extends StatelessWidget {
  const AiOrb({super.key, this.size = 32});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(
            colors: [
              scheme.primary,
              scheme.tertiary,
              scheme.error,
              scheme.secondary,
              scheme.primary,
            ],
          ),
        ),
        alignment: Alignment.center,
        child: Container(
          width: size * 0.5,
          height: size * 0.5,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppSurfaces.of(context).card,
          ),
        ),
      ),
    );
  }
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
    const shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(28)),
    );
    return Material(
      elevation: 2,
      shadowColor: Theme.of(context).colorScheme.shadow.withValues(alpha: 0.4),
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

/// Outlined card-colored pill with a leading emoji or avatar. When
/// [selected] is non-null it acts as a choice and fills in while selected.
class SuggestionPill extends StatelessWidget {
  const SuggestionPill({
    super.key,
    required this.leading,
    required this.label,
    required this.onTap,
  });

  /// Shorthand for a pill led by an emoji.
  SuggestionPill.emoji(
    String emoji, {
    Key? key,
    required String label,
    required VoidCallback onTap,
  }) : this(
         key: key,
         leading: ExcludeSemantics(
           child: Text(emoji, style: const TextStyle(fontSize: 20)),
         ),
         label: label,
         onTap: onTap,
       );

  final Widget leading;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(28),
      side: BorderSide(color: scheme.outlineVariant),
    );
    return Semantics(
      button: true,
      child: Material(
        color: AppSurfaces.of(context).card,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: shape,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  leading,
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(label, style: theme.textTheme.bodyLarge),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
