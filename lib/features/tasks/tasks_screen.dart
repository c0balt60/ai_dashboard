import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../providers/backend_providers.dart';
import '../../utils/time_format.dart';
import '../../widgets/attachments.dart';
import '../../widgets/common.dart';
import '../../widgets/page.dart';
import '../../widgets/sheets/app_sheet.dart';
import '../../widgets/sheets/assign_agent_sheet.dart';
import '../../widgets/sheets/todo_list_sheet.dart';
import '../../widgets/status/status_badge.dart';
import '../../widgets/status/status_visuals.dart';
import '../../widgets/task_tile.dart';
import '../todos/todo_lists_view.dart';

/// Tasks tab with two views picked by chips under the header: the agent queue
/// grouped by state, with finished work tucked away in a collapsible "Done"
/// section, and the user's own to-do lists. Phones stack the queue groups;
/// wide screens show Active, Waiting and Backlog as kanban columns.
class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends ConsumerState<TasksScreen> {
  /// Content width from which the open groups become side-by-side columns.
  static const _kanbanWidth = 900.0;

  static const _openSections = [
    ('Active', TaskState.active, 'Nothing running right now.'),
    ('Waiting', TaskState.waiting, 'No tasks queued for an agent.'),
    ('Backlog', TaskState.backlog, 'The backlog is empty.'),
  ];

  bool _showLists = false;

  Future<void> _newList() async {
    final id = await showTodoListSheet(context);
    if (id != null && mounted) context.push(AppRoutes.todoList(id));
  }

  @override
  Widget build(BuildContext context) {
    final byState = ref.watch(tasksByStateProvider);

    return AppPage(
      title: 'Tasks',
      floatingActionButton: _showLists
          ? FloatingActionButton.extended(
              onPressed: _newList,
              icon: const Icon(Icons.playlist_add),
              label: const Text('New list'),
            )
          : FloatingActionButton.extended(
              onPressed: () => context.push(AppRoutes.newTask()),
              icon: const Icon(Icons.add),
              label: const Text('New task'),
            ),
      slivers: [
        SliverToBoxAdapter(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                for (final (lists, label, icon) in [
                  (false, 'Agent queue', Icons.smart_toy_outlined),
                  (true, 'My lists', Icons.checklist),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: Icon(
                        icon,
                        size: 18,
                        color: _showLists == lists
                            ? Theme.of(context).colorScheme.onInverseSurface
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      label: Text(label),
                      selected: _showLists == lists,
                      onSelected: (_) => setState(() => _showLists = lists),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_showLists)
          const SliverToBoxAdapter(child: TodoListsView())
        else
          SliverToBoxAdapter(
            child: AsyncValueView(
              ref.watch(tasksProvider),
              data: (_) {
                final done =
                    [
                      ...?byState[TaskState.completed],
                      ...?byState[TaskState.failed],
                    ]..sort(
                      (a, b) => (b.completedAt ?? b.updatedAt).compareTo(
                        a.completedAt ?? a.updatedAt,
                      ),
                    );

                return LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= _kanbanWidth;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _CountPills(byState: byState, doneCount: done.length),
                        if (wide)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final (i, (title, state, emptyText))
                                    in _openSections.indexed) ...[
                                  if (i > 0) const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        SectionHeader(
                                          title,
                                          count: byState[state]?.length ?? 0,
                                          padding: const EdgeInsets.fromLTRB(
                                            20,
                                            0,
                                            12,
                                            8,
                                          ),
                                        ),
                                        _TaskGroup(
                                          tasks: byState[state] ?? const [],
                                          emptyText: emptyText,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          )
                        else
                          for (final (title, state, emptyText)
                              in _openSections) ...[
                            SectionHeader(
                              title,
                              count: byState[state]?.length ?? 0,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: _TaskGroup(
                                tasks: byState[state] ?? const [],
                                emptyText: emptyText,
                              ),
                            ),
                          ],
                        const SizedBox(height: 12),
                        _DoneSection(done: done),
                      ],
                    );
                  },
                );
              },
            ),
          ),
      ],
    );
  }
}

/// Pills with the task count per group.
class _CountPills extends StatelessWidget {
  const _CountPills({required this.byState, required this.doneCount});

  final Map<TaskState, List<AgentTask>> byState;
  final int doneCount;

  @override
  Widget build(BuildContext context) {
    final pills = [
      for (final state in [
        TaskState.active,
        TaskState.waiting,
        TaskState.backlog,
      ])
        (state.visual(context), byState[state]?.length ?? 0),
      (TaskState.completed.visual(context), doneCount),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, (visual, count)) in pills.indexed)
            _CountPill(
              visual: visual,
              label: i == pills.length - 1 ? 'Done' : visual.label,
              count: count,
            ),
        ],
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({
    required this.visual,
    required this.label,
    required this.count,
  });

  final StatusVisual visual;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppSurfaces.of(context).card,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(visual.icon, size: 16, color: visual.color),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: theme.textTheme.labelLarge)),
          const SizedBox(width: 8),
          Text(
            '$count',
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// The rows of one task group in a rounded block, or its empty text. With
/// [grid], wide screens lay the tasks out as cards.
class _TaskGroup extends StatelessWidget {
  const _TaskGroup({
    required this.tasks,
    required this.emptyText,
    this.grid = false,
  });

  final List<AgentTask> tasks;
  final String emptyText;
  final bool grid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GroupedBlock(
      grid: grid && tasks.isNotEmpty,
      children: [
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Text(
              emptyText,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final task in tasks)
          TaskTile(task, onTap: () => _showTaskDetails(context, task.id)),
      ],
    );
  }
}

/// Collapsible list of completed and failed tasks.
class _DoneSection extends StatelessWidget {
  const _DoneSection({required this.done});

  final List<AgentTask> done;

  @override
  Widget build(BuildContext context) {
    return ExpansionTile(
      key: const PageStorageKey('tasks-done'),
      shape: const Border(),
      collapsedShape: const Border(),
      tilePadding: const EdgeInsets.fromLTRB(36, 0, 24, 0),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      title: SectionHeader(
        'Done',
        count: done.length,
        padding: EdgeInsets.zero,
      ),
      children: [
        _TaskGroup(
          tasks: done,
          emptyText: 'Completed and failed tasks show up here.',
          grid: true,
        ),
      ],
    );
  }
}

Future<void> _showTaskDetails(BuildContext context, String taskId) {
  return showAppSheet<void>(
    context: context,
    builder: (context) => _TaskDetailsSheet(taskId),
  );
}

class _TaskDetailsSheet extends ConsumerWidget {
  const _TaskDetailsSheet(this.taskId);

  final String taskId;

  Future<void> _moveTo(
    BuildContext context,
    WidgetRef ref,
    AgentTask task,
    TaskState state,
    String message,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    await ref.read(backendProvider).updateTaskState(task.id, state);
    navigator.pop();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final task = ref.watch(taskProvider(taskId));

    if (task == null) {
      return const SheetNotice('Task', 'This task no longer exists.');
    }

    final visual = task.state.visual(context);
    final project = ref.watch(projectProvider(task.projectId));
    final agent = task.agentId == null
        ? null
        : ref.watch(agentProvider(task.agentId!));
    final taskChat = switch (task.chatId) {
      final id? => switch (ref.watch(chatProvider(id))) {
        final chat? when chat.agentId == task.agentId => chat,
        _ => null,
      },
      null => null,
    };
    final doneColor = StatusColors.of(context).completed;
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    final doneSteps = task.steps.where((s) => s.done).length;
    final todo = switch (task.todo) {
      final link? =>
        ref
            .watch(todoListProvider(link.listId))
            ?.items
            .where((i) => i.id == link.itemId)
            .firstOrNull,
      null => null,
    };

    final canAssign =
        task.state == TaskState.backlog || task.state == TaskState.waiting;
    final canBacklog = task.state != TaskState.backlog;
    final isOpen = !task.isDone;
    final chatLabel = taskChat == null ? 'Open agent chat' : 'Open task chat';
    void openChat() {
      final router = GoRouter.of(context);
      Navigator.pop(context);
      router.push(
        AppRoutes.agent(
          agent!.id,
          chatId: taskChat?.id,
          projectId: task.projectId,
        ),
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(task.title),
            const SizedBox(height: 8),
            StatusBadge(visual),
            if (task.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(task.description, style: muted),
            ],
            if (task.attachments.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final a in task.attachments)
                    AttachmentChip(
                      name: a.name,
                      size: a.size,
                      onDeleted: () => ref
                          .read(backendProvider)
                          .deleteTaskAttachment(task.id, a.name),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            _SheetBlock(
              children: [
                _DetailRow(
                  icon: Icons.folder_outlined,
                  text: project?.name ?? 'Unknown project',
                ),
                if (todo != null)
                  _DetailRow(
                    icon: Icons.checklist,
                    text: todo.done
                        ? 'From your to-do "${todo.title}" · ticked off'
                        : 'From your to-do "${todo.title}" · ticked off when '
                              'this task completes',
                  ),
                _DetailRow(
                  icon: agent?.type.icon ?? Icons.person_off_outlined,
                  text: agent == null
                      ? 'No agent assigned'
                      : '${agent.name} (${agent.type.label})',
                ),
                _DetailRow(
                  icon: Icons.schedule,
                  text: task.completedAt != null
                      ? 'Finished ${timeAgo(task.completedAt!)}'
                      : 'Created ${timeAgo(task.createdAt)} · updated '
                            '${timeAgo(task.updatedAt)}',
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: task.progress,
                      minHeight: 10,
                      color: visual.color,
                      backgroundColor: visual.color.withValues(alpha: 0.16),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${(task.progress * 100).round()}%',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            if (task.steps.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 20, bottom: 8),
                child: Text(
                  'Steps · $doneSteps/${task.steps.length}',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              _SheetBlock(
                children: [
                  for (final step in task.steps)
                    _DetailRow(
                      icon: step.done
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: step.done ? doneColor : scheme.outline,
                      iconLabel: step.done ? 'Done' : 'Not done',
                      text: step.title,
                      style: step.done
                          ? muted?.copyWith(
                              decoration: TextDecoration.lineThrough,
                            )
                          : null,
                    ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (agent != null && canAssign)
                  FilledButton.tonalIcon(
                    onPressed: openChat,
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: Text(chatLabel),
                  ),
                if (canBacklog)
                  OutlinedButton.icon(
                    onPressed: () => _moveTo(
                      context,
                      ref,
                      task,
                      TaskState.backlog,
                      'Moved to backlog',
                    ),
                    icon: const Icon(Icons.inbox_outlined),
                    label: const Text('Move to backlog'),
                  ),
                if (isOpen)
                  OutlinedButton.icon(
                    onPressed: () => _moveTo(
                      context,
                      ref,
                      task,
                      TaskState.completed,
                      'Marked as completed',
                    ),
                    icon: const Icon(Icons.check),
                    label: const Text('Mark completed'),
                  ),
                if (isOpen)
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: scheme.error),
                    onPressed: () => _moveTo(
                      context,
                      ref,
                      task,
                      TaskState.failed,
                      'Task cancelled',
                    ),
                    icon: const Icon(Icons.close),
                    label: const Text('Cancel'),
                  ),
              ],
            ),
            if (canAssign || agent != null) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: canAssign
                      ? () => showAssignAgentSheet(
                          context,
                          taskId: task.id,
                          projectId: task.projectId,
                        )
                      : openChat,
                  icon: Icon(
                    canAssign
                        ? Icons.person_add_alt
                        : Icons.chat_bubble_outline,
                  ),
                  label: Text(
                    canAssign
                        ? (agent == null ? 'Assign agent' : 'Reassign')
                        : chatLabel,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A block inside a sheet, whose own background is already the card color.
class _SheetBlock extends StatelessWidget {
  const _SheetBlock({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16),
            child,
          ],
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.text,
    this.iconLabel,
    this.color,
    this.style,
  });

  final IconData icon;
  final String? iconLabel;
  final String text;
  final Color? color;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            semanticLabel: iconLabel,
            color: color ?? theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: style ?? theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
