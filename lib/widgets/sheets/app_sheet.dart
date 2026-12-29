import 'package:flutter/material.dart';

import '../layout.dart';

/// Opens a modal bottom sheet the way every sheet in the app expects: over
/// the nav bar, keyboard-aware and inside the safe area. Phones get a drag
/// handle; desktop windows drop it and rely on the close button in
/// [SheetHeader].
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    showDragHandle: !Breakpoints.isDesktop(context),
    builder: builder,
  );
}

/// Asks before doing something that can't be undone; true once confirmed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          child: Text(action),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Title row at the top of a sheet, with an optional [trailing] widget. On
/// desktop, where sheets have no drag handle, it ends in a close button.
class SheetHeader extends StatelessWidget {
  const SheetHeader(
    this.title, {
    super.key,
    this.trailing,
    this.padding = EdgeInsets.zero,
  });

  final String title;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final desktop = Breakpoints.isDesktop(context);
    Widget heading = Text(title, style: Theme.of(context).textTheme.titleLarge);
    if (trailing case final trailing?) {
      heading = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: heading),
          const SizedBox(width: 12),
          trailing,
        ],
      );
    }
    if (!desktop) return Padding(padding: padding, child: heading);

    return Padding(
      padding: const EdgeInsets.only(top: 12).add(padding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            // Lines the first row of the title up with the close button.
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: heading,
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.maybePop(context),
          ),
        ],
      ),
    );
  }
}

/// A whole sheet that only explains why there is nothing to show, e.g. when
/// what it was opened for is gone.
class SheetNotice extends StatelessWidget {
  const SheetNotice(this.title, this.message, {super.key});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(title, padding: const EdgeInsets.fromLTRB(24, 0, 16, 0)),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Text(message),
          ),
        ],
      ),
    );
  }
}

/// Asks for a chat's new title; null when cancelled or left blank.
Future<String?> askChatTitle(BuildContext context, String initial) async {
  final title = (await showDialog<String>(
    context: context,
    builder: (context) => _RenameChatDialog(initial),
  ))?.trim();
  return title == null || title.isEmpty ? null : title;
}

class _RenameChatDialog extends StatefulWidget {
  const _RenameChatDialog(this.initial);

  final String initial;

  @override
  State<_RenameChatDialog> createState() => _RenameChatDialogState();
}

class _RenameChatDialogState extends State<_RenameChatDialog> {
  late final _title = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Rename chat'),
    content: TextField(
      controller: _title,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(labelText: 'Title'),
      onSubmitted: (value) => Navigator.pop(context, value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _title.text),
        child: const Text('Save'),
      ),
    ],
  );
}
