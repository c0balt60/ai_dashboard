import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../data/backend/http_backend.dart' show BackendException;
import '../../data/models/models.dart';
import '../../providers/backend_providers.dart';
import '../../utils/time_format.dart';
import '../../widgets/common.dart';
import '../../widgets/composer.dart';
import '../../widgets/page.dart';
import '../../widgets/sheets/app_sheet.dart';
import '../../widgets/status/status_visuals.dart';

/// Home: every chat across agents and projects, searchable, with a composer
/// that starts a new one.
class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({super.key});

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  bool _searching = false;

  String? _pickedAgent;

  /// [_pickedProject] counts only once set, since null means "No project".
  bool _projectPicked = false;
  String? _pickedProject;

  /// The defaults when the composer was focused, so that agents starting or
  /// finishing meanwhile don't change where the prompt goes.
  ({Agent? agent, String? projectId})? _pinned;

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() => _searching = true);
    // Autofocus alone doesn't take the focus from the composer.
    _searchFocus.requestFocus();
  }

  void _closeSearch() => setState(() {
    _searching = false;
    _search.clear();
  });

  /// Where a new session goes: the owner's picks, else the most recently
  /// active agent that is free and the project it is in.
  ({Agent? agent, String? projectId}) _target() {
    final agents = ref.read(agentsProvider).value ?? const <Agent>[];
    final free = [...agents.where((a) => a.status != AgentStatus.running)]
      ..sort((a, b) => b.lastActive.compareTo(a.lastActive));
    final agent =
        agents
            .where((a) => a.id == (_pickedAgent ?? _pinned?.agent?.id))
            .firstOrNull ??
        free.firstOrNull ??
        ref.read(defaultChatAgentProvider);
    final keepPick =
        _projectPicked &&
        (_pickedProject == null ||
            ref.read(projectProvider(_pickedProject!)) != null);
    return (
      agent: agent,
      projectId: keepPick
          ? _pickedProject
          : agent != null && agent.id == _pinned?.agent?.id
          ? _pinned?.projectId
          : agent?.projectId,
    );
  }

  Future<void> _start(String text, List<FileUpload> files) async {
    final (:agent, :projectId) = _target();
    if (agent == null) {
      throw BackendException('No agents are available on your PC.');
    }
    final backend = ref.read(backendProvider);
    if (await _isMidTurn(agent)) {
      await _queue(agent, projectId, text, files);
      return;
    }
    final chat = await backend.createChat(agent.id, projectId: projectId);
    final sending = backend.sendPrompt(chat.id, text, files: files);
    if (mounted) {
      unawaited(context.push(AppRoutes.agent(agent.id, chatId: chat.id)));
    }
    // The composer gives the text and files back when this fails.
    await sending;
    _resetTarget();
  }

  /// Whether [agent] can't take a prompt now: it is working, or it stopped in
  /// the middle of a turn to ask something.
  Future<bool> _isMidTurn(Agent agent) async {
    if (agent.status == AgentStatus.running) return true;
    final active = ref.read(chatProvider(agent.activeChatId ?? ''));
    if (agent.status != AgentStatus.waiting || active == null) return false;
    final messages = await ref
        .read(backendProvider)
        .watchMessages(active.id)
        .first
        .timeout(
          const Duration(seconds: 8),
          onTimeout: () =>
              throw BackendException('Your PC is not answering. Try again.'),
        );
    return messages.lastOrNull?.isOpenQuestion ?? false;
  }

  /// Hands the prompt to a busy [agent] as a task, which gets a session of its
  /// own once the agent is free. Tasks need a project and can't be commands.
  Future<void> _queue(
    Agent agent,
    String? projectId,
    String text,
    List<FileUpload> files,
  ) async {
    if (projectId == null || text.startsWith('/')) {
      throw BackendException(
        projectId == null
            ? '${agent.name} is busy. Pick a project to queue this, or '
                  'another agent.'
            : '${agent.name} is busy and commands can\'t be queued.',
      );
    }
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final firstLine = text.isEmpty ? files.first.name : text.split('\n').first;
    final title = firstLine.characters.length > 80
        ? '${firstLine.characters.take(79)}…'
        : firstLine;
    await ref
        .read(backendProvider)
        .createTask(
          title,
          projectId,
          agentId: agent.id,
          description: text == title ? '' : text,
          files: files,
        );
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Queued. It starts when ${agent.name} is free.'),
          persist: false,
          action: SnackBarAction(
            label: 'View',
            onPressed: () => router.go(AppRoutes.tasks),
          ),
        ),
      );
    _resetTarget();
  }

  /// The next session starts from the defaults again, since the agent just
  /// used is busy.
  void _resetTarget() {
    if (!mounted) return;
    setState(() {
      _pinned = null;
      _pickedAgent = null;
      _projectPicked = false;
      _pickedProject = null;
    });
  }

  Future<void> _chooseAgent(String? current) => _showList(
    'Choose agent',
    (context, ref) => [
      for (final a in ref.watch(agentsProvider).value ?? const <Agent>[])
        ListTile(
          selected: a.id == current,
          title: Text(a.name),
          subtitle: Text(a.status.visual(context).label),
          trailing: a.id == current ? const Icon(Icons.check) : null,
          onTap: () {
            Navigator.pop(context);
            setState(() => _pickedAgent = a.id);
          },
        ),
    ],
  );

  Future<void> _chooseProject(String? current) => _showList(
    'Choose project',
    (context, ref) => [
      for (final (id, name) in [
        (null, 'No project'),
        for (final p in ref.watch(projectsProvider).value ?? const <Project>[])
          (p.id, p.name),
      ])
        ListTile(
          selected: id == current,
          title: Text(name),
          trailing: id == current ? const Icon(Icons.check) : null,
          onTap: () {
            Navigator.pop(context);
            setState(() {
              _projectPicked = true;
              _pickedProject = id;
            });
          },
        ),
    ],
  );

  Future<void> _showList(
    String title,
    List<Widget> Function(BuildContext context, WidgetRef ref) rows,
  ) => showAppSheet<void>(
    context: context,
    builder: (_) => Consumer(
      builder: (context, ref, _) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(
              title,
              padding: const EdgeInsets.fromLTRB(20, 0, 16, 8),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 16),
                children: rows(context, ref),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _sessionActions(Session session) {
    final (:chat, :project, agent: _, status: _) = session;
    return _showList(_title(chat), (sheet, _) {
      Widget action(IconData icon, String label, VoidCallback run) => ListTile(
        leading: Icon(icon),
        title: Text(label),
        onTap: () {
          Navigator.pop(sheet);
          run();
        },
      );
      return [
        if (project != null)
          action(
            Icons.folder_outlined,
            'Open project',
            () => context.push(AppRoutes.project(project.id)),
          ),
        if (!chat.isDefault) ...[
          action(Icons.edit_outlined, 'Rename', () => _rename(chat)),
          action(Icons.delete_outline, 'Delete', () => _delete(chat)),
        ],
      ];
    });
  }

  Future<void> _rename(AgentChat chat) async {
    final backend = ref.read(backendProvider);
    final title = await askChatTitle(context, chat.displayTitle);
    if (title != null) await backend.renameChat(chat.id, title);
  }

  Future<void> _delete(AgentChat chat) async {
    final backend = ref.read(backendProvider);
    final confirmed = await confirmAction(
      context,
      title: 'Delete "${chat.displayTitle}"?',
      message: 'Its messages are deleted too.',
      action: 'Delete',
    );
    if (confirmed) await backend.deleteChat(chat.id);
  }

  @override
  Widget build(BuildContext context) {
    final agents = ref.watch(agentsProvider);
    final chats = ref.watch(chatsProvider);
    final sessions = ref.watch(sessionsProvider);
    // Watched so that _target and the composer follow changes.
    ref.watch(projectsProvider);
    final (:agent, :projectId) = _target();
    final project = projectId == null
        ? null
        : ref.watch(projectProvider(projectId));
    final options = agent == null
        ? null
        : ref.watch(agentOptionsProvider(agent.id));

    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeSearch();
      },
      child: AppPage(
        title: 'Sessions',
        actions: [
          IconButton(
            tooltip: 'Search',
            icon: const Icon(Icons.search),
            onPressed: _openSearch,
          ),
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            onSelected: (run) => run(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => context.push(AppRoutes.newTask()),
                child: const Text('New task'),
              ),
              PopupMenuItem(
                value: () => context.go(AppRoutes.settings),
                child: const Text('Settings'),
              ),
            ],
          ),
        ],
        // Hidden rather than removed while searching, to keep the draft.
        bottomBar: Offstage(
          offstage: _searching,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focused) {
              if (focused) _pinned ??= _target();
            },
            child: Composer(
              hint: 'Start a session…',
              commands: options?.commands ?? const [],
              onSend: _start,
              controls: [
                ComposerPill(
                  agent?.name ?? 'No agent',
                  tooltip: 'Choose agent',
                  onPressed: () => _chooseAgent(agent?.id),
                ),
                ComposerPill(
                  project?.name ?? 'No project',
                  tooltip: 'Choose project',
                  onPressed: () => _chooseProject(project?.id),
                ),
              ],
            ),
          ),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: _searching ? _searchField() : const _PcRow(),
          ),
          if (agents.value == null || chats.value == null)
            SliverToBoxAdapter(
              child: AsyncValueView<Object>(
                agents.value == null ? agents : chats,
                data: (_) => const SizedBox.shrink(),
              ),
            )
          else
            SliverToBoxAdapter(child: _sessions(sessions)),
        ],
      ),
    );
  }

  Widget _searchField() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
    child: TextField(
      controller: _search,
      focusNode: _searchFocus,
      autofocus: true,
      textInputAction: TextInputAction.search,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: 'Search sessions',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: IconButton(
          tooltip: _search.text.isEmpty ? 'Close search' : 'Clear',
          icon: const Icon(Icons.close),
          onPressed: _search.text.isEmpty
              ? _closeSearch
              : () => setState(_search.clear),
        ),
      ),
    ),
  );

  Widget _sessions(List<Session> all) {
    final query = _search.text.trim().toLowerCase();
    final shown = query.isEmpty
        ? all
        : all.where(
            (s) => [
              _title(s.chat),
              s.project?.name ?? '',
              s.agent.name,
            ].any((text) => text.toLowerCase().contains(query)),
          );
    if (shown.isEmpty) {
      return query.isEmpty
          ? const EmptyState(
              icon: Icons.forum_outlined,
              message: 'No sessions yet. Start one below.',
            )
          : const EmptyState(
              icon: Icons.search_off,
              message: 'No sessions match your search.',
            );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (title, needsYou) in const [
          ('Needs you', true),
          ('Recent', false),
        ])
          if (shown.any((s) => s.needsYou == needsYou)) ...[
            SectionHeader(title),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: GroupedBlock(
                children: [
                  for (final s in shown)
                    if (s.needsYou == needsYou)
                      _SessionRow(
                        s,
                        key: ValueKey(s.chat.id),
                        onLongPress: s.chat.isDefault && s.project == null
                            ? null
                            : () => _sessionActions(s),
                      ),
                ],
              ),
            ),
          ],
      ],
    );
  }
}

String _title(AgentChat chat) => chat.isDefault ? 'General' : chat.displayTitle;

/// The PC the sessions run on and the state of the link to it.
class _PcRow extends ConsumerWidget {
  const _PcRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(connectionStatusProvider).value?.visual(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GroupedBlock(
        children: [
          ListTile(
            leading: Icon(Icons.desktop_windows_outlined, color: link?.color),
            title: const Text('Main PC'),
            subtitle: Text(link?.label ?? 'Demo data'),
            onTap: () => context.go(AppRoutes.settings),
          ),
        ],
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow(this.session, {super.key, required this.onLongPress});

  final Session session;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (:chat, :agent, :project, :status) = session;
    final colors = StatusColors.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final words = switch (status) {
      AgentStatus.waiting => 'Waiting for you',
      AgentStatus.failed => 'Failed',
      AgentStatus.running => 'Working',
      AgentStatus.completed || AgentStatus.idle => null,
    };
    final indicator = switch (status) {
      AgentStatus.running => SizedBox.square(
        dimension: 14,
        child: CircularProgressIndicator(strokeWidth: 2, color: colors.running),
      ),
      AgentStatus.waiting => Icon(
        Icons.circle,
        size: 12,
        color: colors.waiting,
      ),
      AgentStatus.failed => Icon(
        Icons.error_outline,
        size: 18,
        color: colors.failed,
      ),
      AgentStatus.completed || AgentStatus.idle => Icon(
        Icons.circle_outlined,
        size: 12,
        color: colors.idle,
      ),
    };

    return ListTile(
      minTileHeight: 56,
      title: Text(_title(chat), maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              ?words,
              ?project?.name,
              agent.name,
              timeAgo(chat.updatedAt),
            ].join(' · '),
            style: muted,
          ),
          if (status == AgentStatus.running && agent.activity.isNotEmpty)
            Text(
              agent.activity,
              style: muted,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
      trailing: SizedBox(width: 20, child: Center(child: indicator)),
      onTap: () => context.push(AppRoutes.agent(agent.id, chatId: chat.id)),
      onLongPress: onLongPress,
    );
  }
}
