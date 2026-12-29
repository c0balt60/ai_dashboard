/// Riverpod access to the [AgentBackend] and derived, UI-ready views of its
/// data. Screens should watch these rather than the backend directly.
library;

import 'package:agent_core/agent_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backend/http_backend.dart';
import 'settings_provider.dart';

/// The mock or the PC server, following the connection settings. Changing
/// the mode, URL or token swaps the backend and every stream restarts.
final backendProvider = Provider<AgentBackend>((ref) {
  final (mode, url, token) = ref.watch(
    settingsProvider.select(
      (s) => (s.connectionMode, s.serverUrl, s.authToken),
    ),
  );
  final AgentBackend backend =
      mode == ConnectionMode.server && isValidServerUrl(url)
      ? HttpAgentBackend(baseUrl: Uri.parse(url), token: token)
      : MockAgentBackend(simulate: ref.read(settingsProvider).simulate);
  ref.onDispose(backend.dispose);
  return backend;
});

/// The live link to the PC server, or null while showing demo data.
final connectionStatusProvider = StreamProvider<ConnectionStatus?>((ref) {
  final backend = ref.watch(backendProvider);
  return backend is HttpAgentBackend ? backend.connection : Stream.value(null);
});

final agentsProvider = StreamProvider<List<Agent>>(
  (ref) => ref.watch(backendProvider).watchAgents(),
);

final projectsProvider = StreamProvider<List<Project>>(
  (ref) => ref.watch(backendProvider).watchProjects(),
);

final tasksProvider = StreamProvider<List<AgentTask>>(
  (ref) => ref.watch(backendProvider).watchTasks(),
);

/// Every agent's chats, most recently active first.
final chatsProvider = StreamProvider<List<AgentChat>>(
  (ref) => ref
      .watch(backendProvider)
      .watchChats()
      .map(
        (chats) =>
            [...chats]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      ),
);

final chatProvider = Provider.family<AgentChat?, String>((ref, id) {
  final chats = ref.watch(chatsProvider).value ?? const [];
  return chats.where((c) => c.id == id).firstOrNull;
});

/// One agent's chats, most recently active first.
final agentChatsProvider = Provider.family<List<AgentChat>, String>((
  ref,
  agentId,
) {
  final chats = ref.watch(chatsProvider).value ?? const [];
  return chats.where((c) => c.agentId == agentId).toList();
});

/// The agent's most recently active chat, limited to [projectId] when given.
/// Null while chats load or when the agent has no chat in that project yet.
final latestChatProvider =
    Provider.family<AgentChat?, ({String agentId, String? projectId})>((
      ref,
      key,
    ) {
      final chats = ref.watch(agentChatsProvider(key.agentId));
      return chats
          .where((c) => key.projectId == null || c.projectId == key.projectId)
          .firstOrNull;
    });

/// A chat as the sessions list shows it. [status] is the agent's while this is
/// the chat it last worked in, otherwise [AgentStatus.idle].
typedef Session = ({
  AgentChat chat,
  Agent agent,
  Project? project,
  AgentStatus status,
});

extension SessionState on Session {
  /// Whether the owner has to answer, reply or look at a failure.
  bool get needsYou =>
      status == AgentStatus.waiting || status == AgentStatus.failed;
}

/// Every agent's chats, most recently active first, without the general chats
/// that were never used.
final sessionsProvider = Provider<List<Session>>((ref) {
  final agents = {
    for (final a in ref.watch(agentsProvider).value ?? const <Agent>[]) a.id: a,
  };
  final projects = {
    for (final p in ref.watch(projectsProvider).value ?? const <Project>[])
      p.id: p,
  };
  final chats = ref.watch(chatsProvider).value ?? const <AgentChat>[];
  final activeChats = <String, String>{};
  for (final c in chats) {
    activeChats.putIfAbsent(c.agentId, () => c.id);
  }
  // An older server doesn't say, so the latest chat stands in; so it does
  // when the active chat was deleted.
  for (final a in agents.values) {
    if (a.activeChatId case final id? when chats.any((c) => c.id == id)) {
      activeChats[a.id] = id;
    }
  }
  return [
    for (final c in chats)
      if (agents[c.agentId] case final agent?)
        if (!c.isDefault ||
            c.updatedAt.isAfter(c.createdAt) ||
            agent.activeChatId == c.id)
          (
            chat: c,
            agent: agent,
            project: projects[c.projectId],
            status: activeChats[c.agentId] == c.id
                ? agent.status
                : AgentStatus.idle,
          ),
  ];
});

final messagesProvider = StreamProvider.family<List<ChatMessage>, String>(
  (ref, chatId) => ref.watch(backendProvider).watchMessages(chatId),
);

/// What each agent's CLI offers: its models and slash commands.
final agentOptionsListProvider = StreamProvider<List<AgentOptions>>(
  (ref) => ref.watch(backendProvider).watchAgentOptions(),
);

/// One agent's models and slash commands, or null until the PC lists them.
final agentOptionsProvider = Provider.family<AgentOptions?, String>((ref, id) {
  final all = ref.watch(agentOptionsListProvider).value ?? const [];
  return all.where((o) => o.agentId == id).firstOrNull;
});

final agentProvider = Provider.family<Agent?, String>((ref, id) {
  final agents = ref.watch(agentsProvider).value ?? const [];
  return agents.where((a) => a.id == id).firstOrNull;
});

/// The agent a new chat opens with: the most recently active one, so "Ask an
/// agent" picks up where the owner last left off.
final defaultChatAgentProvider = Provider<Agent?>((ref) {
  final agents = ref.watch(agentsProvider).value ?? const [];
  return agents.fold<Agent?>(
    null,
    (best, a) =>
        best == null || a.lastActive.isAfter(best.lastActive) ? a : best,
  );
});

final projectProvider = Provider.family<Project?, String>((ref, id) {
  final projects = ref.watch(projectsProvider).value ?? const [];
  return projects.where((p) => p.id == id).firstOrNull;
});

final taskProvider = Provider.family<AgentTask?, String>((ref, id) {
  final tasks = ref.watch(tasksProvider).value ?? const [];
  return tasks.where((t) => t.id == id).firstOrNull;
});

final agentsForProjectProvider = Provider.family<List<Agent>, String>((
  ref,
  projectId,
) {
  final agents = ref.watch(agentsProvider).value ?? const [];
  return agents.where((a) => a.belongsTo(projectId)).toList();
});

/// Tasks for one project, most recently updated first.
final tasksForProjectProvider = Provider.family<List<AgentTask>, String>((
  ref,
  projectId,
) {
  final tasks = ref.watch(tasksProvider).value ?? const [];
  return tasks.where((t) => t.projectId == projectId).toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
});

/// Every [TaskState] mapped to its tasks. Open states are oldest first (queue
/// order); finished states are newest first.
final tasksByStateProvider = Provider<Map<TaskState, List<AgentTask>>>((ref) {
  final tasks = ref.watch(tasksProvider).value ?? const [];
  return {
    for (final state in TaskState.values)
      state: tasks.where((t) => t.state == state).toList()
        ..sort(
          (a, b) => switch (state) {
            TaskState.completed ||
            TaskState.failed => (b.completedAt ?? b.updatedAt).compareTo(
              a.completedAt ?? a.updatedAt,
            ),
            _ => a.createdAt.compareTo(b.createdAt),
          },
        ),
  };
});

/// The user's to-do lists, most recently updated first.
final todoListsProvider = StreamProvider<List<TodoList>>(
  (ref) => ref
      .watch(backendProvider)
      .watchTodoLists()
      .map(
        (lists) =>
            [...lists]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
      ),
);

/// The most recent agent task created from the to-do item with this id.
final taskForTodoProvider = Provider.family<AgentTask?, String>((ref, itemId) {
  final tasks = ref.watch(tasksProvider).value ?? const [];
  return tasks
      .where((t) => t.todo?.itemId == itemId)
      .fold<AgentTask?>(
        null,
        (best, t) =>
            best == null || t.createdAt.isAfter(best.createdAt) ? t : best,
      );
});

final todoListProvider = Provider.family<TodoList?, String>((ref, id) {
  final lists = ref.watch(todoListsProvider).value ?? const [];
  return lists.where((l) => l.id == id).firstOrNull;
});

/// One list's items split into open (soonest due first, undated last) and
/// done (most recently finished first).
final todoItemsProvider =
    Provider.family<({List<TodoItem> open, List<TodoItem> done}), String>((
      ref,
      listId,
    ) {
      final items = ref.watch(todoListProvider(listId))?.items ?? const [];
      final open = items.where((i) => !i.done).toList()
        ..sort((a, b) {
          final byDue = switch ((a.dueDate, b.dueDate)) {
            (null, null) => 0,
            (null, _) => 1,
            (_, null) => -1,
            (final x?, final y?) => x.compareTo(y),
          };
          return byDue != 0 ? byDue : a.createdAt.compareTo(b.createdAt);
        });
      final done = items.where((i) => i.done).toList()
        ..sort(
          (a, b) => (b.completedAt ?? b.createdAt).compareTo(
            a.completedAt ?? a.createdAt,
          ),
        );
      return (open: open, done: done);
    });

/// Projects that currently have at least one running or waiting agent.
final activeProjectIdsProvider = Provider<Set<String>>((ref) {
  final agents = ref.watch(agentsProvider).value ?? const [];
  return {
    for (final a in agents)
      if (a.isBusy && a.projectId != null) a.projectId!,
  };
});

/// Most recent log entries across all projects.
final recentActivityProvider =
    Provider<List<({Project project, LogEntry entry})>>((ref) {
      final projects = ref.watch(projectsProvider).value ?? const [];
      final entries = [
        for (final p in projects)
          for (final e in p.log) (project: p, entry: e),
      ]..sort((a, b) => b.entry.at.compareTo(a.entry.at));
      return entries.take(20).toList();
    });

class DashboardStats {
  const DashboardStats({
    required this.activeAgents,
    required this.totalAgents,
    required this.runningTasks,
    required this.queuedTasks,
    required this.testPassRate,
    required this.completedLast24h,
    required this.completedPerDay,
  });

  final int activeAgents;
  final int totalAgents;
  final int runningTasks;
  final int queuedTasks;

  /// Share of passing tests across each project's latest run, or null when no
  /// runs exist.
  final double? testPassRate;
  final int completedLast24h;

  /// Completed-task counts for the last 7 days, oldest first; the last entry
  /// is today.
  final List<int> completedPerDay;
}

final dashboardStatsProvider = Provider<DashboardStats>((ref) {
  final agents = ref.watch(agentsProvider).value ?? const [];
  final tasks = ref.watch(tasksProvider).value ?? const [];
  final projects = ref.watch(projectsProvider).value ?? const [];
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  var passed = 0;
  var total = 0;
  for (final p in projects) {
    final run = p.latestTestRun;
    if (run == null || run.status == TestStatus.running) continue;
    passed += run.passed;
    total += run.total;
  }

  final completed = tasks
      .where((t) => t.state == TaskState.completed && t.completedAt != null)
      .map((t) => t.completedAt!)
      .toList();
  final perDay = List<int>.filled(7, 0);
  for (final at in completed) {
    final day = DateTime(at.year, at.month, at.day);
    final daysAgo = today.difference(day).inDays;
    if (daysAgo >= 0 && daysAgo < 7) perDay[6 - daysAgo]++;
  }

  return DashboardStats(
    activeAgents: agents.where((a) => a.status == AgentStatus.running).length,
    totalAgents: agents.length,
    runningTasks: tasks.where((t) => t.state == TaskState.active).length,
    queuedTasks: tasks
        .where(
          (t) => t.state == TaskState.waiting || t.state == TaskState.backlog,
        )
        .length,
    testPassRate: total == 0 ? null : passed / total,
    completedLast24h: completed
        .where((at) => now.difference(at).inHours < 24)
        .length,
    completedPerDay: perDay,
  );
});
