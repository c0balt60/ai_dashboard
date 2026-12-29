import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../providers/backend_providers.dart';
import '../../utils/time_format.dart';
import '../../widgets/attachments.dart';
import '../../widgets/common.dart';
import '../../widgets/layout.dart';
import '../../widgets/prompt_bar.dart';
import '../../widgets/sheets/app_sheet.dart';
import '../../widgets/sheets/assign_agent_sheet.dart';
import '../../widgets/sheets/model_sheet.dart';
import '../../widgets/sheets/usage_sheet.dart';
import '../../widgets/status/agent_avatar.dart';
import '../../widgets/status/status_visuals.dart';
import 'agent_turn_widgets.dart';
import 'chat_markdown.dart';

const _chatMaxWidth = 820.0;

/// Claude Code caches a conversation for an hour after its last request.
/// Once that lapses, the next prompt sends the whole context again at the
/// cache-write price, which is the main cost of returning to a long chat.
const _cacheTtl = Duration(hours: 1);
const _coldContextTokens = 50000;

bool _isCold(ContextUsage? context) =>
    context != null &&
    context.usedTokens >= _coldContextTokens &&
    DateTime.now().difference(context.updatedAt) > _cacheTtl;

/// Full-screen chat with one agent: what it is working on, a greeting with
/// suggestions while the chat is empty, the conversation, and a composer for
/// new prompts.
///
/// An agent has a general chat plus any number of chats per project. The
/// screen opens [chatId], else the agent's latest chat in [projectId] (or a
/// new one there, created on the first prompt), else its latest chat overall.
/// Tapping the title lists the agent's chats and switches agent.
class AgentChatScreen extends ConsumerStatefulWidget {
  const AgentChatScreen({
    super.key,
    required this.agentId,
    this.chatId,
    this.projectId,
  });

  final String agentId;
  final String? chatId;
  final String? projectId;

  @override
  ConsumerState<AgentChatScreen> createState() => _AgentChatScreenState();
}

enum _ChatAction { newChat, assign, openProject, rename, stop, clear, delete }

class _AgentChatScreenState extends ConsumerState<AgentChatScreen> {
  final _scroll = ScrollController();
  bool _bannerExpanded = false;

  late String? _chatId = widget.chatId;
  late String? _projectId = widget.projectId;

  /// A new chat in [_projectId] that is created on the first prompt.
  bool _draft = false;

  String? _dismissedColdChat;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// The chat on screen, or null for a draft. While chats are still loading
  /// the agent's general chat stands in, since every agent has one.
  AgentChat? _resolveChat({bool listen = true}) {
    T get<T>(ProviderListenable<T> provider) =>
        listen ? ref.watch(provider) : ref.read(provider);
    if (_chatId case final id?) return get(chatProvider(id));
    if (_draft) return null;
    return get(
      latestChatProvider((agentId: widget.agentId, projectId: _projectId)),
    );
  }

  String? _chatIdOf(AgentChat? chat) =>
      chat?.id ??
      (_chatId == null && _projectId == null && !_draft
          ? widget.agentId
          : null);

  void _openChat(String chatId) => setState(() {
    _chatId = chatId;
    _draft = false;
    _bannerExpanded = false;
  });

  void _startDraft(String? projectId) => setState(() {
    _chatId = null;
    _projectId = projectId;
    _draft = true;
  });

  Future<void> _send(String text, {List<FileUpload> files = const []}) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && files.isEmpty) return;
    final backend = ref.read(backendProvider);
    var chatId = _chatIdOf(_resolveChat(listen: false));
    if (chatId == null) {
      final chat = await backend.createChat(
        widget.agentId,
        projectId: _projectId,
      );
      if (!mounted) return;
      _openChat(chat.id);
      chatId = chat.id;
    }
    final sending = backend.sendPrompt(chatId, trimmed, files: files);
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
    // The composer waits for uploads so it can give the files back if they
    // fail.
    if (files.isNotEmpty) await sending;
  }

  Future<void> _onAction(
    _ChatAction action,
    Agent agent,
    AgentChat? chat,
  ) async {
    final backend = ref.read(backendProvider);
    final projectId = chat == null ? _projectId : chat.projectId;
    switch (action) {
      case _ChatAction.newChat:
        _startDraft(projectId);
      case _ChatAction.assign:
        await showAssignAgentSheet(
          context,
          agentId: agent.id,
          projectId: projectId,
        );
      case _ChatAction.openProject:
        if (projectId ?? agent.projectId case final id?) {
          context.push(AppRoutes.project(id));
        }
      case _ChatAction.rename:
        if (chat == null) return;
        final title = await showDialog<String>(
          context: context,
          builder: (context) => _RenameChatDialog(chat.displayTitle),
        );
        if (title != null && title.trim().isNotEmpty) {
          await backend.renameChat(chat.id, title.trim());
        }
      case _ChatAction.delete:
        if (chat == null) return;
        final confirmed = await confirmAction(
          context,
          title: 'Delete "${chat.displayTitle}"?',
          message: 'Its messages are deleted too.',
          action: 'Delete',
        );
        if (!confirmed || !mounted) return;
        setState(() {
          _chatId = null;
          _projectId = chat.projectId;
          _draft = false;
        });
        await backend.deleteChat(chat.id);
      case _ChatAction.stop:
        final confirmed = await confirmAction(
          context,
          title: 'Stop ${agent.name}?',
          message: agent.currentTaskId != null
              ? 'The agent goes idle and its current task moves back to the '
                    'backlog.'
              : 'The agent goes idle.',
          action: 'Stop',
        );
        if (confirmed) await backend.stopAgent(agent.id);
      case _ChatAction.clear:
        if (_chatIdOf(chat) case final id?) await backend.clearMessages(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final agent = ref.watch(agentProvider(widget.agentId));
    if (agent == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Agent')),
        body: AsyncValueView(
          ref.watch(agentsProvider),
          data: (_) => const Center(
            child: EmptyState(
              icon: Icons.smart_toy_outlined,
              message: 'This agent is no longer available on your PC.',
            ),
          ),
        ),
      );
    }

    final theme = Theme.of(context);
    final options = ref.watch(agentOptionsProvider(agent.id));
    final chat = _resolveChat();
    final chatId = _chatIdOf(chat);
    final projectId = chat == null ? _projectId : chat.projectId;
    final project = projectId == null
        ? null
        : ref.watch(projectProvider(projectId));
    final folderId = projectId ?? agent.projectId;
    final desktopBusy =
        folderId != null &&
        (ref.watch(projectProvider(folderId))?.busyOnDesktop ?? false);
    final chatLabel = [
      ?project?.name,
      switch (chat) {
        null when chatId == null => 'New chat',
        null => 'General',
        AgentChat(isDefault: true) => 'General',
        AgentChat c => c.displayTitle,
      },
    ].join(' · ');
    final messagesAsync = chatId == null
        ? const AsyncValue<List<ChatMessage>>.data([])
        : ref.watch(messagesProvider(chatId));
    // With the keyboard up or in landscape there is no room for the banner
    // details and the quick prompts next to the messages.
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final cramped = keyboardOpen || MediaQuery.sizeOf(context).height < 600;
    final detailsOpen = _bannerExpanded && !cramped;
    final scaler = MediaQuery.textScalerOf(context);
    final visibleHeight =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    // The most the status line and its details take, which the banners and
    // composer must leave free. An unassigned agent's line wraps freely.
    final statusLines = agent.projectId == null
        ? 4
        : cramped
        ? 1
        : 2;
    final reserved =
        math.max(48.0, scaler.scale(14) * 1.5 * statusLines + 8) +
        (detailsOpen ? MediaQuery.sizeOf(context).height * 0.25 : 0);

    void showChats() => _showChatSwitcher(
      context,
      agent: agent,
      currentChatId: chatId,
      onOpen: _openChat,
      onNew: _startDraft,
      projectId: projectId,
    );

    return Scaffold(
      appBar: AppBar(
        centerTitle: true,
        titleSpacing: 0,
        // AppBar caps the title's text scale at 1.34.
        toolbarHeight: math.max(
          56,
          scaler.clamp(maxScaleFactor: 1.34).scale(40) + 20,
        ),
        title: Semantics(
          button: true,
          label: 'Chatting with ${agent.name} in $chatLabel. Switch chat',
          excludeSemantics: true,
          onTap: showChats,
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: showChats,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AgentAvatar(agent, radius: 11),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          agent.name,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(
                        Icons.expand_more,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                  Text(
                    chatLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          PopupMenuButton<_ChatAction>(
            tooltip: 'More',
            onSelected: (action) => _onAction(action, agent, chat),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: _ChatAction.newChat,
                child: Text('New chat'),
              ),
              const PopupMenuItem(
                value: _ChatAction.assign,
                child: Text('Assign to folder / task'),
              ),
              if ((projectId ?? agent.projectId) != null)
                const PopupMenuItem(
                  value: _ChatAction.openProject,
                  child: Text('Open project'),
                ),
              if (chat != null)
                const PopupMenuItem(
                  value: _ChatAction.rename,
                  child: Text('Rename chat'),
                ),
              const PopupMenuItem(
                value: _ChatAction.stop,
                child: Text('Stop agent'),
              ),
              if (chatId != null)
                const PopupMenuItem(
                  value: _ChatAction.clear,
                  child: Text('Clear chat'),
                ),
              if (chat != null && !chat.isDefault)
                const PopupMenuItem(
                  value: _ChatAction.delete,
                  child: Text('Delete chat'),
                ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              ContentWidth(
                maxWidth: _chatMaxWidth,
                child: _WorkingBanner(
                  agent: agent,
                  expanded: detailsOpen,
                  compact: cramped,
                  onToggle: cramped
                      ? null
                      : () =>
                            setState(() => _bannerExpanded = !_bannerExpanded),
                ),
              ),
              Expanded(
                child: AsyncValueView(
                  messagesAsync,
                  data: (messages) => messages.isEmpty
                      ? _Greeting(agent: agent, project: project, onSend: _send)
                      : _MessageList(
                          agent: agent,
                          chatId: chatId!,
                          messages: messages,
                          controller: _scroll,
                        ),
                ),
              ),
              // At large text sizes with the keyboard up, the banners and
              // composer can be taller than the screen, so they scroll with
              // the composer's bottom edge kept in view.
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(0, constraints.maxHeight - reserved),
                ),
                child: SingleChildScrollView(
                  reverse: true,
                  child: Column(
                    children: [
                      if (!detailsOpen)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: visibleHeight * 0.3,
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              children: [
                                if (desktopBusy)
                                  const ContentWidth(
                                    maxWidth: _chatMaxWidth,
                                    child: _DesktopBusyBanner(),
                                  ),
                                if (chatId != null &&
                                    chatId != _dismissedColdChat &&
                                    agent.status != AgentStatus.running &&
                                    _isCold(chat?.context))
                                  ContentWidth(
                                    maxWidth: _chatMaxWidth,
                                    child: _ColdCacheBanner(
                                      usedTokens: chat!.context!.usedTokens,
                                      onNewChat: () => _startDraft(projectId),
                                      onCompact:
                                          options?.commands.any(
                                                (c) => c.name == 'compact',
                                              ) ??
                                              false
                                          ? () => _send('/compact')
                                          : null,
                                      onDismiss: () => setState(
                                        () => _dismissedColdChat = chatId,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      _Composer(
                        hint:
                            messagesAsync.value?.lastOrNull?.isOpenQuestion ??
                                false
                            ? 'Or answer in your own words…'
                            : project == null
                            ? 'Ask ${agent.name} anything…'
                            : 'Ask ${agent.name} about ${project.name}…',
                        modelLabel: describeModel(agent, options),
                        context: chat?.context,
                        commands: options?.commands ?? const [],
                        onModel: () =>
                            showModelSheet(context, agentId: agent.id),
                        onUsage: () => showUsageSheet(
                          context,
                          agentId: agent.id,
                          chatId: chatId,
                          onSend: _send,
                        ),
                        onSend: (text, files) => _send(text, files: files),
                        onSwitchAgent: () => _showAgentSwitcher(
                          context,
                          agent.id,
                          projectId: projectId,
                        ),
                        onAssign: () => showAssignAgentSheet(
                          context,
                          agentId: agent.id,
                          projectId: projectId,
                        ),
                        showQuickPrompts: !keyboardOpen,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown above the composer while Claude Code is running a prompt of its own
/// on the PC in this chat's folder, which a prompt from here could clash with.
class _DesktopBusyBanner extends StatelessWidget {
  const _DesktopBusyBanner();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = StatusColors.of(context).running;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        color: AppSurfaces.of(context).tint(accent, theme.brightness),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Icon(Icons.desktop_windows_outlined, size: 20, color: accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Claude is running a prompt on your PC in this folder. '
                  'Prompting here too may clash with it.',
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown above the composer when the chat's cache has expired, offering the
/// cheaper ways back in before the next prompt re-sends the whole context.
class _ColdCacheBanner extends StatelessWidget {
  const _ColdCacheBanner({
    required this.usedTokens,
    required this.onNewChat,
    this.onCompact,
    required this.onDismiss,
  });

  final int usedTokens;
  final VoidCallback onNewChat;
  final VoidCallback? onCompact;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = StatusColors.of(context).waiting;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        color: AppSurfaces.of(context).tint(accent, theme.brightness),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.savings_outlined, size: 20, color: accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Idle for over an hour, so the next prompt re-sends '
                      'all ${formatTokens(usedTokens)} tokens of this chat.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: onDismiss,
                      child: const Text('Send anyway'),
                    ),
                    if (onCompact != null)
                      OutlinedButton(
                        onPressed: onCompact,
                        child: const Text('Compact'),
                      ),
                    FilledButton.tonal(
                      onPressed: onNewChat,
                      child: const Text('New chat'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One line under the app bar with the agent's status and what it works on,
/// expanding to its folder, branch, task, progress and activity. Without a
/// project it offers to assign one.
class _WorkingBanner extends ConsumerWidget {
  const _WorkingBanner({
    required this.agent,
    required this.expanded,
    required this.compact,
    required this.onToggle,
  });

  final Agent agent;
  final bool expanded;

  /// Keeps the line to one row when height is short.
  final bool compact;

  /// Null while there is no room for the details.
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final project = agent.projectId == null
        ? null
        : ref.watch(projectProvider(agent.projectId!));
    final task = agent.currentTaskId == null
        ? null
        : ref.watch(taskProvider(agent.currentTaskId!));
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final accent = task?.state.visual(context).color ?? scheme.primary;
    final status = agent.status.visual(context);
    final work = project == null
        ? 'Not assigned to a project'
        : expanded || task == null
        ? project.name
        : '${project.name} · ${task.title}';

    final line = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
        child: Row(
          children: [
            Icon(status.icon, size: 20, color: status.color),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: status.label,
                      style: TextStyle(color: status.color),
                    ),
                    TextSpan(text: ' · $work'),
                  ],
                ),
                style: theme.textTheme.titleSmall,
                maxLines: project == null
                    ? null
                    : compact
                    ? 1
                    : 2,
                overflow: project == null ? null : TextOverflow.ellipsis,
              ),
            ),
            if (project == null)
              TextButton(
                onPressed: () =>
                    showAssignAgentSheet(context, agentId: agent.id),
                child: const Text('Assign'),
              )
            else if (onToggle != null)
              AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(Icons.expand_more, color: scheme.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
    if (project == null) return line;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          expanded: onToggle == null ? null : expanded,
          child: InkWell(onTap: onToggle, child: line),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: !expanded
              ? const SizedBox(width: double.infinity)
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.25,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(44, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          agent.workingDir ?? project.path,
                          style: muted?.copyWith(fontFamily: 'monospace'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (agent.branch != null) ...[
                          const SizedBox(height: 6),
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: InfoChip(
                              agent.branch!,
                              icon: Icons.call_split,
                            ),
                          ),
                        ],
                        if (task != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            task.title,
                            style: theme.textTheme.bodyMedium,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: task.progress,
                                    minHeight: 6,
                                    color: accent,
                                    backgroundColor: accent.withValues(
                                      alpha: 0.18,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '${(task.progress * 100).round()}%',
                                style: theme.textTheme.labelMedium,
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 8),
                        Text(
                          agent.activity,
                          style: muted,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Lists the agent's chats grouped into General and one section per project
/// (every project the agent belongs to, even without chats yet), each with a
/// button for a new chat there. The header switches to another agent.
Future<void> _showChatSwitcher(
  BuildContext context, {
  required Agent agent,
  required String? currentChatId,
  required ValueChanged<String> onOpen,
  required ValueChanged<String?> onNew,
  String? projectId,
}) {
  final screenContext = context;
  return showAppSheet<void>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final theme = Theme.of(context);
        final chats = ref.watch(agentChatsProvider(agent.id));
        final projectIds = {
          ...agent.projectIds,
          for (final c in chats) ?c.projectId,
        };
        final general = [
          ...chats.where((c) => c.isDefault),
          ...chats.where((c) => c.projectId == null && !c.isDefault),
        ];

        void pick(VoidCallback action) {
          Navigator.pop(sheetContext);
          action();
        }

        Widget section(String title, {required VoidCallback onAdd}) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: 'New chat in $title',
                icon: const Icon(Icons.add_comment_outlined),
                onPressed: () => pick(onAdd),
              ),
            ],
          ),
        );

        Widget tile(AgentChat chat) => ListTile(
          selected: chat.id == currentChatId,
          leading: Icon(
            chat.isDefault ? Icons.home_outlined : Icons.forum_outlined,
          ),
          title: Text(
            chat.isDefault ? 'General' : chat.displayTitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text('Active ${timeAgo(chat.updatedAt)}'),
          trailing: chat.id == currentChatId ? const Icon(Icons.check) : null,
          onTap: () => pick(() => onOpen(chat.id)),
        );

        List<Widget> rows(Iterable<AgentChat> list) => [
          for (final (i, chat) in list.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 20, endIndent: 20),
            tile(chat),
          ],
        ];

        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                'Chats with ${agent.name}',
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
                trailing: TextButton.icon(
                  onPressed: () => pick(
                    () => _showAgentSwitcher(
                      screenContext,
                      agent.id,
                      projectId: projectId,
                    ),
                  ),
                  icon: const Icon(Icons.swap_horiz),
                  label: const Text('Agent'),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 16),
                  children: [
                    section('General', onAdd: () => onNew(null)),
                    ...rows(general),
                    for (final id in projectIds) ...[
                      section(
                        ref.watch(projectProvider(id))?.name ?? 'Project',
                        onAdd: () => onNew(id),
                      ),
                      ...rows(chats.where((c) => c.projectId == id)),
                      if (!chats.any((c) => c.projectId == id))
                        ListTile(
                          leading: const Icon(Icons.chat_bubble_outline),
                          title: const Text('Start a chat here'),
                          onTap: () => pick(() => onNew(id)),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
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
  Widget build(BuildContext context) {
    return AlertDialog(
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
}

/// Lets the owner move this chat to another agent; the new chat replaces
/// this one so back still returns to where the chat was opened from. Inside
/// a project chat the other agent opens on its chat for the same project.
Future<void> _showAgentSwitcher(
  BuildContext context,
  String currentId, {
  String? projectId,
}) {
  final router = GoRouter.of(context);
  return showAppSheet<void>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final agents = ref.watch(agentsProvider).value ?? const [];
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHeader(
                'Chat with',
                padding: EdgeInsets.fromLTRB(20, 0, 16, 8),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 16),
                  children: [
                    for (final agent in agents)
                      ListTile(
                        selected: agent.id == currentId,
                        leading: AgentAvatar(agent, radius: 16),
                        title: Text(
                          agent.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${agent.status.visual(context).label} · '
                          '${agent.type.label} · ${agent.activity}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: agent.id == currentId
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () {
                          Navigator.pop(sheetContext);
                          if (agent.id != currentId) {
                            router.pushReplacement(
                              AppRoutes.agent(agent.id, projectId: projectId),
                            );
                          }
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Empty-chat welcome: a large greeting and tappable suggestion pills that
/// send their prompt straight away.
class _Greeting extends ConsumerWidget {
  const _Greeting({
    required this.agent,
    required this.project,
    required this.onSend,
  });

  final Agent agent;

  /// The chat's project, or null in a general chat.
  final Project? project;
  final ValueChanged<String> onSend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final task = agent.currentTaskId == null
        ? null
        : ref.watch(taskProvider(agent.currentTaskId!));
    final project = this.project;
    final suggestions = project == null
        ? const [
            ('💡', 'Explain a concept I keep forgetting'),
            ('📝', 'Draft a commit message style guide'),
            ('🧭', 'Help me plan my next feature'),
          ]
        : [
            if (task != null && task.projectId == project.id)
              ('▶️', 'Continue with "${task.title}"'),
            ('🧪', 'Run the tests and fix any failures'),
            ('📋', "Summarize what you've done so far"),
            ('🔍', 'Review the latest changes for bugs'),
            ('🌿', 'Commit your changes on a new branch'),
          ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final column = math.min(constraints.maxWidth, _chatMaxWidth);
        final side = 24 + (constraints.maxWidth - column) / 2;
        return ListView(
          padding: EdgeInsets.fromLTRB(side, 32, side, 16),
          children: [
            PromptGreeting(
              project == null
                  ? 'Good to see you again! What can ${agent.name} help with?'
                  : 'Good to see you again! What should ${agent.name} work on '
                        'in ${project.name}?',
            ),
            const SizedBox(height: 24),
            for (final (emoji, prompt) in suggestions)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: SuggestionPill.emoji(
                    emoji,
                    label: prompt,
                    onTap: () => onSend(prompt),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Which side of the chat a message sits on, so an agent's thinking,
/// questions and replies group together.
enum _Side { user, system, agent }

_Side _sideOf(MessageRole role) => switch (role) {
  MessageRole.user => _Side.user,
  MessageRole.system => _Side.system,
  _ => _Side.agent,
};

class _MessageList extends StatelessWidget {
  const _MessageList({
    required this.agent,
    required this.chatId,
    required this.messages,
    required this.controller,
  });

  final Agent agent;
  final String chatId;
  final List<ChatMessage> messages;
  final ScrollController controller;

  @override
  Widget build(BuildContext context) {
    final typing =
        agent.status == AgentStatus.running &&
        messages.isNotEmpty &&
        messages.last.role == MessageRole.user;

    return LayoutBuilder(
      builder: (context, constraints) {
        // The list spans the full width so the wheel and scrollbar work
        // anywhere, while side padding centers a column of _chatMaxWidth.
        final column = math.min(constraints.maxWidth, _chatMaxWidth);
        final side = 12 + (constraints.maxWidth - column) / 2;
        final bubbleWidth = math.min(column * 0.78, 560.0);
        // The list is reversed so it sticks to the newest message; index 0 is
        // the bottom of the screen (the typing indicator, when shown).
        final offset = typing ? 1 : 0;
        return ListView.builder(
          controller: controller,
          reverse: true,
          padding: EdgeInsets.fromLTRB(side, 12, side, 8),
          itemCount: messages.length + offset,
          itemBuilder: (context, i) {
            if (typing && i == 0) return _TypingIndicator(agent.type);
            final index = messages.length - 1 - (i - offset);
            final message = messages[index];
            final newer = index + 1 < messages.length
                ? messages[index + 1]
                : null;
            final older = index > 0 ? messages[index - 1] : null;
            final side = _sideOf(message.role);
            final showAvatar = newer == null || _sideOf(newer.role) != side;
            final Widget child = switch (message.role) {
              MessageRole.thinking => _AgentRow(
                agent.type,
                showAvatar: showAvatar,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: bubbleWidth),
                  child: ThinkingBubble(
                    steps: message.steps,
                    live: newer == null && agent.status == AgentStatus.running,
                  ),
                ),
              ),
              MessageRole.question => _AgentRow(
                agent.type,
                showAvatar: showAvatar,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: math.min(column - 40, 620),
                  ),
                  child: QuestionCard(
                    key: ValueKey(message.id),
                    chatId: chatId,
                    message: message,
                  ),
                ),
              ),
              _ => _MessageBubble(
                message: message,
                agentType: agent.type,
                showAvatar: showAvatar,
                maxWidth: bubbleWidth,
              ),
            };
            return Padding(
              padding: EdgeInsets.only(
                top: older != null && _sideOf(older.role) == side ? 4 : 10,
              ),
              child: child,
            );
          },
        );
      },
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    required this.message,
    required this.agentType,
    required this.showAvatar,
    required this.maxWidth,
  });

  final ChatMessage message;
  final AgentType agentType;
  final bool showAvatar;
  final double maxWidth;

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: message.text));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Message copied')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final surfaces = AppSurfaces.of(context);

    if (message.role == MessageRole.system) {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: surfaces.card,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Text(
            '${message.text} · ${clockTime(message.at)}',
            textAlign: TextAlign.center,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    final isUser = message.role == MessageRole.user;
    final background = isUser ? scheme.primary : surfaces.card;
    final foreground = isUser ? scheme.onPrimary : scheme.onSurface;
    const radius = Radius.circular(22);
    const tail = Radius.circular(6);

    final bubble = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Material(
        color: background,
        borderRadius: BorderRadius.only(
          topLeft: radius,
          topRight: radius,
          bottomLeft: !isUser && showAvatar ? tail : radius,
          bottomRight: isUser && showAvatar ? tail : radius,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onLongPress: () => _copy(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.attachments.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final a in message.attachments)
                          AttachmentChip(name: a.name, size: a.size),
                      ],
                    ),
                  ),
                // The time sits beside short texts and wraps to its own
                // right-aligned line under longer ones.
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    if (isUser && message.text.isNotEmpty)
                      Text(
                        message.text,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: foreground,
                        ),
                      )
                    else if (!isUser)
                      ChatMarkdown(message.text, color: foreground),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        clockTime(message.at),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: foreground.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (isUser) {
      return Align(alignment: AlignmentDirectional.centerEnd, child: bubble);
    }
    return _AgentRow(agentType, showAvatar: showAvatar, child: bubble);
  }
}

/// Lines [child] up on the agent's side, next to its icon on the last entry
/// of a group.
class _AgentRow extends StatelessWidget {
  const _AgentRow(this.type, {required this.showAvatar, required this.child});

  final AgentType type;
  final bool showAvatar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _AgentIcon(type, visible: showAvatar),
        const SizedBox(width: 8),
        Flexible(child: child),
      ],
    );
  }
}

class _AgentIcon extends StatelessWidget {
  const _AgentIcon(this.type, {this.visible = true});

  final AgentType type;
  final bool visible;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Visibility.maintain(
      visible: visible,
      child: CircleAvatar(
        radius: 14,
        backgroundColor: scheme.secondaryContainer,
        foregroundColor: scheme.onSecondaryContainer,
        child: Icon(type.icon, size: 16),
      ),
    );
  }
}

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator(this.type);

  final AgentType type;

  @override
  State<_TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<_TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Each dot rises and falls during its own slice of the cycle, staggered by
  /// a fifth of a cycle so the bounce travels left to right.
  double _lift(int dot) {
    final t = (_controller.value - dot * 0.2) % 1.0;
    return t < 0.5 ? math.sin(t / 0.5 * math.pi) : 0;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _AgentIcon(widget.type),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppSurfaces.of(context).card,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(22),
                topRight: Radius.circular(22),
                bottomRight: Radius.circular(22),
                bottomLeft: Radius.circular(6),
              ),
            ),
            child: Semantics(
              label: 'Agent is typing',
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Transform.translate(
                          offset: Offset(0, -4 * _lift(i)),
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.4 + 0.6 * _lift(i),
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
        ],
      ),
    );
  }
}

/// Quick-prompt chips above a rounded composer card: attached files, then
/// "+" (attach files, take a photo or assign), the message field and send, and
/// under them a quiet line with the slash-command button, the model and effort
/// picker and the context meter. Typing `/` lists the agent's slash commands
/// above the card. On desktop and web, Enter sends and Shift+Enter inserts a
/// newline; on phones Enter always inserts a newline. Files pasted or dropped
/// on the page are attached too.
class _Composer extends StatefulWidget {
  const _Composer({
    required this.hint,
    required this.modelLabel,
    required this.context,
    required this.commands,
    required this.onModel,
    required this.onUsage,
    required this.onSend,
    required this.onSwitchAgent,
    required this.onAssign,
    required this.showQuickPrompts,
  });

  final String hint;
  final String modelLabel;
  final ContextUsage? context;
  final List<SlashCommand> commands;
  final VoidCallback onModel;
  final VoidCallback onUsage;
  final Future<void> Function(String text, List<FileUpload> files) onSend;
  final VoidCallback onSwitchAgent;
  final VoidCallback onAssign;
  final bool showQuickPrompts;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  static const _quickPrompts = [
    'Run tests',
    'Summarize progress',
    'Commit changes',
    'Continue',
  ];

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
  void didUpdateWidget(_Composer oldWidget) {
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
    final scheme = theme.colorScheme;
    final chipLabel = theme.textTheme.titleSmall?.copyWith(
      color: scheme.onSurface,
    );

    return FileDropTarget(
      onFiles: _attach,
      child: SafeArea(
        top: false,
        child: ContentWidth(
          maxWidth: _chatMaxWidth,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ValueListenableBuilder(
                  valueListenable: _controller,
                  builder: (context, value, _) {
                    if (!widget.showQuickPrompts ||
                        _matches(value.text).isNotEmpty) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          children: [
                            ActionChip(
                              tooltip: 'Switch agent',
                              padding: const EdgeInsets.all(10),
                              label: Icon(
                                Icons.auto_awesome_outlined,
                                size: 20,
                                color: scheme.onSurface,
                              ),
                              onPressed: widget.onSwitchAgent,
                            ),
                            for (final label in _quickPrompts)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: ActionChip(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                  label: Text(label, style: chipLabel),
                                  onPressed: () => _send(label),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: CompositedTransformTarget(
                    link: _cardLink,
                    child: OverlayPortal(
                      controller: _commandList,
                      overlayChildBuilder: _buildCommandList,
                      child: PromptBarFrame(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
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
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                AttachButton(
                                  icon: Icons.add,
                                  tooltip: 'Attach or assign',
                                  onFiles: _attach,
                                  extraItems: [
                                    MenuItemButton(
                                      leadingIcon: const Icon(
                                        Icons.drive_file_move,
                                      ),
                                      onPressed: widget.onAssign,
                                      child: const Text(
                                        'Assign to folder / task',
                                      ),
                                    ),
                                  ],
                                ),
                                Expanded(
                                  child: TextField(
                                    controller: _controller,
                                    focusNode: _focus,
                                    minLines: 1,
                                    maxLines:
                                        MediaQuery.textScalerOf(context)
                                                .scale(16) >
                                            24
                                        ? 3
                                        : 5,
                                    keyboardType: TextInputType.multiline,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    style: theme.textTheme.bodyLarge,
                                    decoration: InputDecoration(
                                      hintText: widget.hint,
                                      hintMaxLines: 2,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      filled: false,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 12,
                                          ),
                                    ),
                                  ),
                                ),
                                ValueListenableBuilder(
                                  valueListenable: _controller,
                                  builder: (context, value, _) =>
                                      IconButton.filled(
                                        tooltip: enterSubmitsPrompt
                                            ? 'Send (Enter)'
                                            : 'Send',
                                        onPressed:
                                            _uploading ||
                                                value.text.trim().isEmpty &&
                                                    _files.isEmpty
                                            ? null
                                            : _submit,
                                        icon: const Icon(Icons.arrow_upward),
                                      ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                if (widget.commands.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Slash commands',
                                    color: scheme.onSurfaceVariant,
                                    onPressed: _startCommand,
                                    icon: const Text(
                                      '/',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                Expanded(
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: _ModelButton(
                                      label: widget.modelLabel,
                                      onPressed: widget.onModel,
                                    ),
                                  ),
                                ),
                                _ContextButton(
                                  widget.context,
                                  onPressed: widget.onUsage,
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

/// Quiet text naming the agent's model and effort, e.g. "Opus 5.5 · High", that
/// opens the picker.
class _ModelButton extends StatelessWidget {
  const _ModelButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Tooltip(
      message: 'Model and effort',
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
            Flexible(
              child: Text(
                label,
                style: theme.textTheme.labelMedium,
                maxLines: 2,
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
class _ContextButton extends StatelessWidget {
  const _ContextButton(this.usage, {required this.onPressed});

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
