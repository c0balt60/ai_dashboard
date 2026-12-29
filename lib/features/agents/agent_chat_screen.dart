import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
import '../../widgets/composer.dart';
import '../../widgets/layout.dart';
import '../../widgets/page.dart';
import '../../widgets/prompt_bar.dart';
import '../../widgets/sheets/app_sheet.dart';
import '../../widgets/sheets/assign_agent_sheet.dart';
import '../../widgets/sheets/model_sheet.dart';
import '../../widgets/sheets/usage_sheet.dart';
import '../../widgets/status/agent_avatar.dart';
import '../../widgets/status/status_visuals.dart';
import 'agent_turn_widgets.dart';
import 'chat_markdown.dart';

/// Claude Code caches a conversation for an hour after its last request.
/// Once that lapses, the next prompt sends the whole context again at the
/// cache-write price, which is the main cost of returning to a long chat.
const _cacheTtl = Duration(hours: 1);
const _coldContextTokens = 50000;

bool _isCold(ContextUsage? context) =>
    context != null &&
    context.usedTokens >= _coldContextTokens &&
    DateTime.now().difference(context.updatedAt) > _cacheTtl;

/// Full-screen chat with one agent: a greeting with suggestions while the chat
/// is empty, the conversation, and a composer for new prompts.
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

enum _ChatAction { assign, openProject, rename, stop, clear, delete }

class _AgentChatScreenState extends ConsumerState<AgentChatScreen> {
  final _scroll = ScrollController();

  late String? _chatId = widget.chatId;
  late String? _projectId = widget.projectId;

  /// A new chat in [_projectId] that is created on the first prompt.
  bool _draft = false;

  /// The chat being created for a draft, shared by prompts sent meanwhile.
  Future<AgentChat>? _creating;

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

  /// A chat just created can be missing from the list for a moment, so
  /// [_chatId] counts without it.
  String? _chatIdOf(AgentChat? chat) =>
      chat?.id ??
      _chatId ??
      (_projectId == null && !_draft ? widget.agentId : null);

  void _openChat(String chatId) => setState(() {
    _chatId = chatId;
    _draft = false;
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
      try {
        final chat = await (_creating ??= backend.createChat(
          widget.agentId,
          projectId: _projectId,
        ));
        chatId = chat.id;
      } finally {
        _creating = null;
      }
      // The prompt still goes out when the owner has left the page.
      if (mounted) _openChat(chatId);
    }
    final sending = backend.sendPrompt(chatId, trimmed, files: files);
    if (_scroll.hasClients) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
    // The composer gives the text and files back when this fails.
    await sending;
  }

  Future<void> _onAction(
    _ChatAction action,
    Agent agent,
    AgentChat? chat,
  ) async {
    final backend = ref.read(backendProvider);
    final projectId = chat == null ? _projectId : chat.projectId;
    switch (action) {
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
        final title = await askChatTitle(context, chat.displayTitle);
        if (title != null) await backend.renameChat(chat.id, title);
      case _ChatAction.delete:
        if (chat == null) return;
        final confirmed = await confirmAction(
          context,
          title: 'Delete "${chat.displayTitle}"?',
          message: 'Its messages are deleted too.',
          action: 'Delete',
        );
        if (!confirmed) return;
        await backend.deleteChat(chat.id);
        if (!mounted) return;
        context.canPop() ? context.pop() : context.go(AppRoutes.sessions);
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
        final id = _chatIdOf(chat);
        if (id == null) return;
        final confirmed = await confirmAction(
          context,
          title: 'Clear this chat?',
          message:
              'Its messages are deleted and ${agent.name} starts over '
              'without remembering them.',
          action: 'Clear',
        );
        if (confirmed) await backend.clearMessages(id);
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
    final muted = theme.colorScheme.onSurfaceVariant;
    final options = ref.watch(agentOptionsProvider(agent.id));
    final chat = _resolveChat();
    // Stays in the chat it opened when another one becomes the latest.
    _chatId ??= chat?.id;
    final chatId = _chatIdOf(chat);
    final projectId = chat == null ? _projectId : chat.projectId;
    final project = projectId == null
        ? null
        : ref.watch(projectProvider(projectId));
    final folderId = projectId ?? agent.projectId;
    final desktopBusy =
        folderId != null &&
        (ref.watch(projectProvider(folderId))?.busyOnDesktop ?? false);
    final chatTitle = switch (chat) {
      null when chatId != agent.id => 'New chat',
      null || AgentChat(isDefault: true) => 'General',
      final c => c.displayTitle,
    };
    // The agent's status only counts here while this is the chat it is about.
    final sessions = ref.watch(sessionsProvider);
    final chatStatus =
        sessions.where((s) => s.chat.id == chatId).firstOrNull?.status ??
        AgentStatus.idle;
    final running = chatStatus == AgentStatus.running;
    final busyElsewhere = agent.status == AgentStatus.running && !running;
    final status = chatStatus.visual(context);
    final messagesAsync = chatId == null
        ? const AsyncValue<List<ChatMessage>>.data([])
        : ref.watch(messagesProvider(chatId));
    final openQuestion =
        messagesAsync.value?.lastOrNull?.isOpenQuestion ?? false;
    // Not MediaQuery.viewInsetsOf, which would rebuild the whole screen on
    // every frame of the keyboard's animation.
    final quickPrompts =
        (messagesAsync.value?.isNotEmpty ?? false) &&
        agent.status != AgentStatus.running &&
        !openQuestion &&
        !KeyboardScope.isOpen(context);

    void showChats() => _showChatSwitcher(
      context,
      agent: agent,
      currentChatId: chatId,
      onOpen: _openChat,
      onNew: _startDraft,
      projectId: projectId,
    );

    final title = Semantics(
      button: true,
      label:
          'Chatting with ${agent.name} in '
          '${[?project?.name, chatTitle].join(' · ')}. Switch chat',
      value: status.label,
      excludeSemantics: true,
      onTap: showChats,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: showChats,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                chatTitle,
                style: theme.textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Row(
                children: [
                  Icon(status.icon, size: 14, color: status.color),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: status.label,
                            style: TextStyle(color: status.color),
                          ),
                          TextSpan(
                            text: ['', agent.name, ?project?.name].join(' · '),
                          ),
                        ],
                      ),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: muted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    final more = PopupMenuButton<_ChatAction>(
      tooltip: 'More',
      onSelected: (action) => _onAction(action, agent, chat),
      itemBuilder: (context) => [
        const PopupMenuItem(
          value: _ChatAction.assign,
          child: Text('Assign to folder / task'),
        ),
        if ((projectId ?? agent.projectId) != null)
          const PopupMenuItem(
            value: _ChatAction.openProject,
            child: Text('Open project'),
          ),
        if (chat != null && !chat.isDefault)
          const PopupMenuItem(
            value: _ChatAction.rename,
            child: Text('Rename chat'),
          ),
        const PopupMenuItem(value: _ChatAction.stop, child: Text('Stop agent')),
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
    );

    // Built outside the LayoutBuilder below, so that the keyboard resizing the
    // body only lays them out again instead of rebuilding them.
    final conversation = AsyncValueView(
      messagesAsync,
      data: (messages) => messages.isEmpty
          ? _Greeting(agent: agent, project: project, onSend: _send)
          : _MessageList(
              key: ValueKey(chatId),
              running: running,
              chatId: chatId!,
              messages: messages,
              controller: _scroll,
            ),
    );
    final banners = SingleChildScrollView(
      child: Column(
        children: [
          if (desktopBusy)
            const ContentWidth(
              maxWidth: chatMaxWidth,
              child: _DesktopBusyBanner(),
            ),
          if (chatId != null &&
              chatId != _dismissedColdChat &&
              agent.status != AgentStatus.running &&
              _isCold(chat?.context))
            ContentWidth(
              maxWidth: chatMaxWidth,
              child: _ColdCacheBanner(
                usedTokens: chat!.context!.usedTokens,
                onNewChat: () => _startDraft(projectId),
                onCompact:
                    options?.commands.any((c) => c.name == 'compact') ?? false
                    ? () => _send('/compact')
                    : null,
                onDismiss: () => setState(() => _dismissedColdChat = chatId),
              ),
            ),
        ],
      ),
    );
    final composer = Composer(
      hint: openQuestion
          ? 'Or answer in your own words…'
          : busyElsewhere
          ? '${agent.name} is working in another chat'
          : project == null
          ? 'Ask ${agent.name} anything…'
          : 'Ask ${agent.name} about ${project.name}…',
      commands: options?.commands ?? const [],
      onSend: (text, files) => _send(text, files: files),
      onStop: running ? () => _onAction(_ChatAction.stop, agent, chat) : null,
      quickPrompts: quickPrompts
          ? const [
              'Continue',
              'Run tests',
              'Summarize progress',
              'Commit changes',
            ]
          : const [],
      menuItems: [
        MenuItemButton(
          leadingIcon: const Icon(Icons.drive_file_move),
          onPressed: () => showAssignAgentSheet(
            context,
            agentId: agent.id,
            projectId: projectId,
          ),
          child: const Text('Assign to folder / task'),
        ),
      ],
      controls: [
        ComposerPill(
          describeModel(agent, options),
          tooltip: 'Model and effort',
          onPressed: () => showModelSheet(context, agentId: agent.id),
        ),
      ],
      trailing: ContextButton(
        chat?.context,
        onPressed: () => showUsageSheet(
          context,
          agentId: agent.id,
          chatId: chatId,
          onSend: _send,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        centerTitle: false,
        titleSpacing: 12,
        // AppBar caps the title's text scale at 1.34.
        toolbarHeight: math.max(
          64,
          MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: 1.34)
                  .scale(40) +
              24,
        ),
        title: Row(
          children: [
            const HeaderLeading(),
            Expanded(child: title),
            const SizedBox(width: 8),
            HeaderCapsule(
              children: [
                IconButton(
                  tooltip: 'New chat',
                  icon: const Icon(Icons.add_comment_outlined),
                  onPressed: () => _startDraft(projectId),
                ),
                more,
              ],
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              Expanded(child: conversation),
              // At large text sizes with the keyboard up, the banners and
              // composer can be taller than the screen, so they scroll with
              // the composer's bottom edge kept in view.
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: constraints.maxHeight),
                child: SingleChildScrollView(
                  reverse: true,
                  child: Column(
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight * 0.3,
                        ),
                        child: banners,
                      ),
                      composer,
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

/// Where the agent is working, at the top of the chats sheet: folder, branch,
/// task, progress and activity, or a button to assign it somewhere.
class _WorkSummary extends ConsumerWidget {
  const _WorkSummary({required this.agentId, required this.onAssign});

  final String agentId;
  final VoidCallback onAssign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agent = ref.watch(agentProvider(agentId));
    if (agent == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final project = agent.projectId == null
        ? null
        : ref.watch(projectProvider(agent.projectId!));
    final task = agent.currentTaskId == null
        ? null
        : ref.watch(taskProvider(agent.currentTaskId!));
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final folder = agent.workingDir ?? project?.path;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          if (folder != null)
            Text(
              folder,
              style: muted?.copyWith(fontFamily: 'monospace'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          if (agent.branch case final branch?)
            InfoChip(branch, icon: Icons.call_split),
          if (task != null) ...[
            Text(
              '${task.title} · ${(task.progress * 100).round()}%',
              style: theme.textTheme.bodyMedium,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            LinearProgressIndicator(
              value: task.progress,
              color: task.state.visual(context).color,
              borderRadius: BorderRadius.circular(4),
            ),
          ],
          Text(
            agent.activity,
            style: muted,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (agent.projectId == null)
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Not assigned to a project', style: muted),
                TextButton(onPressed: onAssign, child: const Text('Assign')),
              ],
            ),
        ],
      ),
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
                    _WorkSummary(
                      agentId: agent.id,
                      onAssign: () => pick(
                        () => showAssignAgentSheet(
                          screenContext,
                          agentId: agent.id,
                        ),
                      ),
                    ),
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

/// Empty-chat welcome: a large greeting and suggestion rows that send their
/// prompt straight away.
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
    final theme = Theme.of(context);
    final task = agent.currentTaskId == null
        ? null
        : ref.watch(taskProvider(agent.currentTaskId!));
    final project = this.project;
    final suggestions = project == null
        ? const [
            (Icons.lightbulb_outline, 'Explain a concept I keep forgetting'),
            (Icons.edit_note, 'Draft a commit message style guide'),
            (Icons.explore_outlined, 'Help me plan my next feature'),
          ]
        : [
            if (task != null && task.projectId == project.id)
              (Icons.play_arrow_outlined, 'Continue with "${task.title}"'),
            (Icons.science_outlined, 'Run the tests and fix any failures'),
            (Icons.summarize_outlined, "Summarize what you've done so far"),
            (Icons.search, 'Review the latest changes for bugs'),
            (Icons.call_split, 'Commit your changes on a new branch'),
          ];

    return ListView(
      padding: const EdgeInsets.only(top: 32, bottom: 16),
      children: [
        ContentWidth(
          maxWidth: chatMaxWidth,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PromptGreeting(
                  project == null
                      ? 'Good to see you again! What can ${agent.name} help with?'
                      : 'Good to see you again! What should ${agent.name} work on '
                            'in ${project.name}?',
                ),
                const SizedBox(height: 24),
                for (final (icon, prompt) in suggestions)
                  Semantics(
                    button: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => onSend(prompt),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Icon(
                                icon,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Text(
                                  prompt,
                                  style: theme.textTheme.bodyLarge,
                                ),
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
      ],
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

const _typingKey = ValueKey(#typing);

class _MessageList extends StatefulWidget {
  const _MessageList({
    super.key,
    required this.running,
    required this.chatId,
    required this.messages,
    required this.controller,
  });

  final bool running;
  final String chatId;
  final List<ChatMessage> messages;
  final ScrollController controller;

  @override
  State<_MessageList> createState() => _MessageListState();
}

class _MessageListState extends State<_MessageList> {
  /// Messages already on screen or there when the chat opened, which don't
  /// animate in.
  late final Set<String> _seen;

  @override
  void initState() {
    super.initState();
    _seen = {for (final m in widget.messages) m.id};
  }

  final _sliver = GlobalKey();
  late final _physics = _KeepPlacePhysics(_adjustOffset);

  /// While scrolled up, the message being read and how far the scroll offset
  /// is past its bottom edge. Set just before the list changes.
  ({String id, double gap})? _place;

  static bool _isTyping(_MessageList list) =>
      list.running &&
      list.messages.isNotEmpty &&
      list.messages.last.role == MessageRole.user;

  RenderSliverMultiBoxAdaptor? get _list =>
      _sliver.currentContext?.findRenderObject()
          as RenderSliverMultiBoxAdaptor?;

  @override
  void didUpdateWidget(_MessageList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _place = _findPlace(oldWidget);
    if (_place == null) return;
    // Only this frame's change may move the offset, not a later resize.
    WidgetsBinding.instance.addPostFrameCallback((_) => _place = null);
  }

  ({String id, double gap})? _findPlace(_MessageList shown) {
    final controller = widget.controller;
    final list = _list;
    if (list == null || controller.positions.length != 1) return null;
    final offset = controller.offset;
    // At the bottom the list sticks to the newest message.
    if (offset <= 24) return null;
    ({String id, double gap})? place;
    for (
      var child = list.firstChild;
      child != null;
      child = list.childAfter(child)
    ) {
      final index =
          shown.messages.length -
          1 -
          (list.indexOf(child) - (_isTyping(shown) ? 1 : 0));
      final bottom = list.childScrollOffset(child);
      if (bottom == null || index < 0 || index >= shown.messages.length) {
        continue;
      }
      place = (id: shown.messages[index].id, gap: offset - bottom);
      // The first one whose bottom edge shows; one below it may still grow.
      if (bottom >= offset) break;
    }
    return place;
  }

  /// The offset that keeps [_place] where it was, now that the list is laid
  /// out again. A long new message can leave it outside the laid out part;
  /// then this moves to the end of that part, which lays out further.
  double _adjustOffset(double offset) {
    final place = _place;
    final list = _list;
    if (place == null || list == null) return offset;
    final at = widget.messages.indexWhere((m) => m.id == place.id);
    if (at < 0) return offset;
    final index = widget.messages.length - 1 - at + (_isTyping(widget) ? 1 : 0);
    for (
      var child = list.firstChild;
      child != null;
      child = list.childAfter(child)
    ) {
      final bottom = list.childScrollOffset(child);
      if (bottom == null) continue;
      if (list.indexOf(child) == index) return bottom + place.gap;
    }
    final laidOut = list.constraints;
    return math.max(
      offset,
      laidOut.scrollOffset + laidOut.cacheOrigin + list.geometry!.cacheExtent,
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = widget.messages;
    final typing = _isTyping(widget);
    // The list is reversed so it sticks to the newest message; index 0 is the
    // bottom of the screen (the typing indicator, when shown).
    final offset = typing ? 1 : 0;
    final positions = {for (final (i, m) in messages.indexed) m.id: i};

    return Stack(
      children: [
        Positioned.fill(
          child: CustomScrollView(
            controller: widget.controller,
            physics: _physics,
            reverse: true,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.only(top: 12, bottom: 8),
                sliver: SliverList.builder(
                  key: _sliver,
                  itemCount: messages.length + offset,
                  findChildIndexCallback: (key) {
                    if (key == _typingKey) return typing ? 0 : null;
                    final index = positions[(key as ValueKey<String>).value];
                    return index == null
                        ? null
                        : messages.length - 1 - index + offset;
                  },
                  itemBuilder: (context, i) {
                    if (typing && i == 0) {
                      return const _TypingIndicator(key: _typingKey);
                    }
                    final index = messages.length - 1 - (i - offset);
                    final message = messages[index];
                    final older = index > 0 ? messages[index - 1] : null;
                    return _Entrance(
                      key: ValueKey(message.id),
                      animate: _seen.add(message.id),
                      child: _MessageItem(
                        chatId: widget.chatId,
                        message: message,
                        live: index == messages.length - 1 && widget.running,
                        gap:
                            older != null &&
                                _sideOf(older.role) == _sideOf(message.role)
                            ? 8
                            : 20,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 8,
          child: Center(child: _ScrollToLatest(widget.controller)),
        ),
      ],
    );
  }
}

/// Lets the message list correct its offset while it is being laid out, so
/// messages arriving below don't move what the owner is reading.
class _KeepPlacePhysics extends ScrollPhysics {
  const _KeepPlacePhysics(this.adjust, {super.parent});

  final double Function(double offset) adjust;

  @override
  _KeepPlacePhysics applyTo(ScrollPhysics? ancestor) =>
      _KeepPlacePhysics(adjust, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) => adjust(
    super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    ),
  );
}

/// A button back to the newest message once scrolled well away from it. Only
/// this rebuilds as the list scrolls.
class _ScrollToLatest extends StatelessWidget {
  const _ScrollToLatest(this.controller);

  final ScrollController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) =>
        controller.positions.length == 1 && controller.offset > 600
        ? HeaderCapsule(
            children: [
              IconButton(
                tooltip: 'Scroll to latest',
                icon: const Icon(Icons.arrow_downward),
                onPressed: () => controller.animateTo(
                  0,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                ),
              ),
            ],
          )
        : const SizedBox.shrink(),
  );
}

/// Fades and slides [child] in if [animate] is set when it first appears.
class _Entrance extends StatelessWidget {
  const _Entrance({super.key, required this.animate, required this.child});

  final bool animate;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    // A later change of begin alone doesn't restart the animation.
    tween: Tween(begin: animate ? 0 : 1, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200),
    curve: Curves.easeOut,
    builder: (context, t, child) => Opacity(
      opacity: t,
      child: Transform.translate(offset: Offset(0, 8 * (1 - t)), child: child),
    ),
    child: child,
  );
}

/// One entry of the conversation: the owner's bubble, a plain Markdown reply,
/// a system note, a thinking row or a question card.
class _MessageItem extends StatelessWidget {
  const _MessageItem({
    required this.chatId,
    required this.message,
    required this.live,
    required this.gap,
  });

  final String chatId;
  final ChatMessage message;

  /// Whether this is the newest message of a running agent.
  final bool live;
  final double gap;

  /// The time and Copy, on long press.
  void _showActions(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    showAppSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(
              clockTime(message.at),
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
            ),
            ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Copy'),
              onTap: () {
                Navigator.pop(context);
                Clipboard.setData(ClipboardData(text: message.text));
                messenger
                  ..hideCurrentSnackBar()
                  ..showSnackBar(
                    const SnackBar(content: Text('Message copied')),
                  );
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget pressable(Widget child) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => _showActions(context),
      child: child,
    );

    final attachments = message.attachments.isEmpty
        ? null
        : Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final a in message.attachments)
                AttachmentChip(name: a.name, size: a.size),
            ],
          );

    final Widget child = switch (message.role) {
      MessageRole.thinking => ThinkingBubble(steps: message.steps, live: live),
      MessageRole.question => Align(
        alignment: AlignmentDirectional.centerStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: QuestionCard(chatId: chatId, message: message),
        ),
      ),
      MessageRole.system => pressable(
        Text(
          message.text,
          textAlign: TextAlign.center,
          style: theme.textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
      MessageRole.user => Padding(
        padding: const EdgeInsetsDirectional.only(start: 48),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          child: pressable(
            Container(
              constraints: const BoxConstraints(maxWidth: 600),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  ?attachments,
                  if (message.text.isNotEmpty)
                    Text(
                      message.text,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: scheme.onSurface,
                        height: 1.5,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
      MessageRole.agent => pressable(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            ?attachments,
            ChatMarkdown(message.text, color: scheme.onSurface),
          ],
        ),
      ),
    };

    return ContentWidth(
      maxWidth: chatMaxWidth,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, gap, 20, 0),
        child: SizedBox(width: double.infinity, child: child),
      ),
    );
  }
}

class _TypingIndicator extends StatefulWidget {
  const _TypingIndicator({super.key});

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
    return ContentWidth(
      maxWidth: chatMaxWidth,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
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
      ),
    );
  }
}
