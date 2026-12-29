/// The prompt composer shared by the sessions home and the agent chat.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/theme.dart';
import '../data/models/models.dart';
import 'attachments.dart';
import 'layout.dart';
import 'prompt_bar.dart';
import 'status/status_visuals.dart';

/// Rounded card with the message field on top and one row of controls under
/// it: "+" (attach files, take a photo, slash commands and [menuItems]), the
/// caller's [controls] and [trailing], and send. While [onStop] is set and
/// nothing is typed, send becomes stop.
///
/// Typing `/` lists the matching [commands] above the card. On desktop and
/// web, Enter sends and Shift+Enter inserts a newline; on phones Enter always
/// inserts a newline. Files pasted or dropped on the page are attached too.
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.hint,
    required this.onSend,
    this.onStop,
    this.commands = const [],
    this.menuItems = const [],
    this.controls = const [],
    this.trailing,
    this.quickPrompts = const [],
  });

  final String hint;

  /// When this throws, the text and files go back into the composer.
  final Future<void> Function(String text, List<FileUpload> files) onSend;
  final VoidCallback? onStop;
  final List<SlashCommand> commands;

  /// Extra entries for the "+" menu.
  final List<Widget> menuItems;

  /// Shrinkable buttons next to "+", such as [ComposerPill]s.
  final List<Widget> controls;
  final Widget? trailing;

  /// Prompts sent as they are from chips above the card. Hidden while typing.
  final List<String> quickPrompts;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _controller = TextEditingController();
  late final _focus = FocusNode(
    onKeyEvent: submitOnEnter(_controller, _submit),
  );
  final _files = <FileUpload>[];
  bool _uploading = false;

  /// The matching commands float above the card in an overlay, so they never
  /// push the chat past the space left by the keyboard.
  final _commandList = OverlayPortalController();
  final _cardLink = LayerLink();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncCommandList);
  }

  @override
  void didUpdateWidget(Composer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCommandList();
  }

  void _syncCommandList() {
    final show = _matches(_controller.text).isNotEmpty;
    if (show == _commandList.isShowing) return;
    show ? _commandList.show() : _commandList.hide();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (_uploading || text.isEmpty && _files.isEmpty) return;
    _controller.clear();
    unawaited(HapticFeedback.lightImpact());
    _send(text);
  }

  /// Sends [text] with the attached files. A failed upload puts the text and
  /// files back, then rethrows so the error shows.
  Future<void> _send(String text) async {
    if (_uploading) return;
    final files = [..._files];
    setState(() {
      _files.clear();
      _uploading = files.isNotEmpty;
    });
    try {
      await widget.onSend(text, files);
    } catch (_) {
      if (mounted) {
        setState(() => _files.insertAll(0, files));
        if (_controller.text.isEmpty) _controller.text = text;
      }
      rethrow;
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _attach(List<FileUpload> files) => setState(() => _files.addAll(files));

  /// Types a `/` where the cursor is, which opens the command list.
  void _startCommand() {
    final value = _controller.value;
    final selection = value.selection;
    final start = selection.isValid ? selection.start : value.text.length;
    final end = selection.isValid ? selection.end : start;
    _controller.value = TextEditingValue(
      text: value.text.replaceRange(start, end, '/'),
      selection: TextSelection.collapsed(offset: start + 1),
    );
    _focus.requestFocus();
  }

  void _pickCommand(SlashCommand command) {
    final text = '/${command.name} ';
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// The commands matching a `/name` being typed, names starting with it
  /// first. Empty once the name is followed by a space.
  List<SlashCommand> _matches(String text) {
    if (!text.startsWith('/') || text.contains(RegExp(r'\s'))) return const [];
    final query = text.substring(1).toLowerCase();
    return [
      ...widget.commands.where((c) => c.name.startsWith(query)),
      ...widget.commands.where(
        (c) => !c.name.startsWith(query) && c.name.contains(query),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return FileDropTarget(
      onFiles: _attach,
      child: SafeArea(
        top: false,
        child: ContentWidth(
          maxWidth: chatMaxWidth,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.quickPrompts.isNotEmpty) _buildQuickPrompts(theme),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: CompositedTransformTarget(
                    link: _cardLink,
                    child: OverlayPortal(
                      controller: _commandList,
                      overlayChildBuilder: _buildCommandList,
                      child: PromptBarFrame(
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_files.isNotEmpty)
                              PendingAttachments(
                                _files,
                                onRemove: (i) =>
                                    setState(() => _files.removeAt(i)),
                              ),
                            if (_uploading)
                              const Padding(
                                padding: EdgeInsets.fromLTRB(12, 8, 12, 0),
                                child: LinearProgressIndicator(),
                              ),
                            TextField(
                              controller: _controller,
                              focusNode: _focus,
                              minLines: 1,
                              maxLines:
                                  MediaQuery.textScalerOf(context).scale(16) >
                                      24
                                  ? 3
                                  : 6,
                              keyboardType: TextInputType.multiline,
                              textCapitalization: TextCapitalization.sentences,
                              style: theme.textTheme.bodyLarge,
                              decoration: InputDecoration(
                                hintText: widget.hint,
                                hintMaxLines: 2,
                                border: InputBorder.none,
                                enabledBorder: InputBorder.none,
                                focusedBorder: InputBorder.none,
                                filled: false,
                                contentPadding: const EdgeInsets.fromLTRB(
                                  12,
                                  10,
                                  12,
                                  6,
                                ),
                              ),
                            ),
                            Row(
                              children: [
                                AttachButton(
                                  icon: Icons.add,
                                  tooltip: 'Add',
                                  onFiles: _attach,
                                  extraItems: [
                                    if (widget.commands.isNotEmpty)
                                      MenuItemButton(
                                        leadingIcon: const Icon(
                                          Icons.keyboard_command_key,
                                        ),
                                        onPressed: _startCommand,
                                        child: const Text('Slash commands'),
                                      ),
                                    ...widget.menuItems,
                                  ],
                                ),
                                Expanded(
                                  child: Row(
                                    children: [
                                      for (final control in widget.controls)
                                        Flexible(child: control),
                                    ],
                                  ),
                                ),
                                ?widget.trailing,
                                ValueListenableBuilder(
                                  valueListenable: _controller,
                                  builder: (context, value, _) =>
                                      _buildSend(value.text.trim().isEmpty),
                                ),
                              ],
                            ),
                          ],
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

  Widget _buildSend(bool empty) {
    final nothing = empty && _files.isEmpty;
    final stop = nothing && !_uploading ? widget.onStop : null;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 180),
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: stop != null
          ? IconButton.filled(
              key: const ValueKey('stop'),
              tooltip: 'Stop agent',
              onPressed: stop,
              icon: const Icon(Icons.stop_rounded),
            )
          : IconButton.filled(
              key: const ValueKey('send'),
              tooltip: enterSubmitsPrompt ? 'Send (Enter)' : 'Send',
              onPressed: _uploading || nothing ? null : _submit,
              icon: const Icon(Icons.arrow_upward),
            ),
    );
  }

  Widget _buildQuickPrompts(ThemeData theme) => ValueListenableBuilder(
    valueListenable: _controller,
    builder: (context, value, _) => value.text.isNotEmpty || _files.isNotEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (final (i, label) in widget.quickPrompts.indexed)
                    Padding(
                      padding: EdgeInsets.only(left: i == 0 ? 0 : 8),
                      child: ActionChip(
                        label: Text(label, style: theme.textTheme.labelLarge),
                        onPressed: () => _send(label),
                      ),
                    ),
                ],
              ),
            ),
          ),
  );

  /// Pins the command list's bottom edge to the top of the composer card,
  /// as wide as the card and at most a third of the room the keyboard leaves.
  Widget _buildCommandList(BuildContext context) {
    final media = MediaQuery.of(context);
    final room =
        media.size.height - media.viewInsets.bottom - media.padding.top;
    return CompositedTransformFollower(
      link: _cardLink,
      showWhenUnlinked: false,
      targetAnchor: Alignment.topLeft,
      followerAnchor: Alignment.bottomLeft,
      child: Align(
        alignment: Alignment.bottomLeft,
        child: SizedBox(
          width: _cardLink.leaderSize?.width,
          child: ValueListenableBuilder(
            valueListenable: _controller,
            builder: (context, value, _) => _CommandList(
              _matches(value.text),
              onPick: _pickCommand,
              maxHeight: math.min(260, room / 3),
            ),
          ),
        ),
      ),
    );
  }
}

/// The agent's slash commands matching what is typed, in a card above the
/// composer. Tapping one fills it in, ready for its arguments.
class _CommandList extends StatelessWidget {
  const _CommandList(
    this.commands, {
    required this.onPick,
    required this.maxHeight,
  });

  final List<SlashCommand> commands;
  final ValueChanged<SlashCommand> onPick;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: AppSurfaces.of(context).card,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: ListView.builder(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 6),
            itemCount: commands.length,
            itemBuilder: (context, i) {
              final c = commands[i];
              return ListTile(
                title: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '/${c.name}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (c.argumentHint.isNotEmpty)
                        TextSpan(
                          text: '  ${c.argumentHint}',
                          style: TextStyle(color: muted),
                        ),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: c.description.isEmpty
                    ? null
                    : Text(
                        c.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                onTap: () => onPick(c),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Quiet pill in the composer's control row naming the current choice, e.g.
/// "Opus 5.5 · High", that opens its picker. Shrinks with an ellipsis.
class ComposerPill extends StatelessWidget {
  const ComposerPill(
    this.label, {
    super.key,
    required this.tooltip,
    required this.onPressed,
    this.leading,
  });

  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Tooltip(
      message: tooltip,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: scheme.onSurfaceVariant,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
        onPressed: onPressed,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 6)],
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(Icons.expand_more, size: 16, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// A ring showing how full the chat's context is, or a usage icon until the
/// agent has reported it. Opens the usage sheet.
class ContextButton extends StatelessWidget {
  const ContextButton(this.usage, {super.key, required this.onPressed});

  final ContextUsage? usage;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final used = usage;
    if (used == null) {
      return IconButton(
        tooltip: 'Usage',
        onPressed: onPressed,
        icon: const Icon(Icons.data_usage),
      );
    }
    final color = usageVisual(context, used.fraction).color;
    return IconButton(
      tooltip: 'Context ${(used.fraction * 100).round()}% used',
      onPressed: onPressed,
      icon: SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(
          value: used.fraction,
          strokeWidth: 3,
          color: color,
          backgroundColor: color.withValues(alpha: 0.2),
        ),
      ),
    );
  }
}
