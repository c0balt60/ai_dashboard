import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../providers/backend_providers.dart';
import '../../utils/time_format.dart';
import '../../widgets/common.dart';
import '../../widgets/page.dart';
import '../../widgets/sheets/app_sheet.dart';
import '../../widgets/sheets/todo_item_sheet.dart';
import '../../widgets/sheets/todo_list_sheet.dart';
import '../../widgets/status/status_visuals.dart';

/// Full-screen view of one of the user's to-do lists: open items soonest due
/// first, with finished ones in a collapsible "Done" section.
class TodoListScreen extends ConsumerWidget {
  const TodoListScreen({super.key, required this.listId});

  final String listId;

  Future<void> _onAction(
    BuildContext context,
    WidgetRef ref,
    _ListAction action,
    TodoList list,
  ) async {
    final backend = ref.read(backendProvider);
    switch (action) {
      case _ListAction.rename:
        await showTodoListSheet(context, listId: list.id);
      case _ListAction.clearDone:
        final done = list.items.where((i) => i.done).toList();
        final confirmed = await confirmAction(
          context,
          title: 'Clear done items?',
          message: '${done.length} done item(s) are deleted from the list.',
          action: 'Clear',
        );
        if (!confirmed) return;
        for (final item in done) {
          await backend.deleteTodoItem(list.id, item.id);
        }
      case _ListAction.delete:
        final confirmed = await confirmAction(
          context,
          title: 'Delete "${list.title}"?',
          message:
              'Its ${list.items.length} item(s) are deleted too. Agent tasks '
              'you created from them are kept.',
          action: 'Delete',
        );
        if (!confirmed || !context.mounted) return;
        final messenger = ScaffoldMessenger.of(context);
        context.pop();
        await backend.deleteTodoList(list.id);
        messenger.showSnackBar(
          SnackBar(content: Text('Deleted "${list.title}"')),
        );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(todoListProvider(listId));
    if (list == null) {
      return AppPage(
        title: 'List',
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: AsyncValueView(
                ref.watch(todoListsProvider),
                data: (_) => const EmptyState(
                  icon: Icons.checklist,
                  message: 'This list no longer exists.',
                ),
              ),
            ),
          ),
        ],
      );
    }

    final theme = Theme.of(context);
    final (:open, :done) = ref.watch(todoItemsProvider(listId));
    final range = dateRange(list.timelineStart, list.timelineEnd);
    final total = list.items.length;

    return AppPage(
      title: list.title,
      subtitle: total == 0 ? null : '${done.length}/$total done',
      actions: [
        PopupMenuButton<_ListAction>(
          tooltip: 'More',
          onSelected: (action) => _onAction(context, ref, action, list),
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: _ListAction.rename,
              child: Text('Rename list'),
            ),
            if (done.isNotEmpty)
              const PopupMenuItem(
                value: _ListAction.clearDone,
                child: Text('Clear done items'),
              ),
            const PopupMenuItem(
              value: _ListAction.delete,
              child: Text('Delete list'),
            ),
          ],
        ),
      ],
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showTodoItemSheet(context, listId: listId),
        icon: const Icon(Icons.add),
        label: const Text('Add item'),
      ),
      slivers: [
        if (total == 0)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: EmptyState(
                icon: Icons.playlist_add,
                message:
                    'Nothing here yet.\nAdd items and tag the projects and '
                    'agents they belong to.',
              ),
            ),
          )
        else
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(36, 8, 36, 0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: done.length / total,
                      minHeight: 8,
                      color: StatusColors.of(context).completed,
                      semanticsLabel: '${done.length} of $total done',
                    ),
                  ),
                ),
                if (range != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(36, 10, 36, 0),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: InfoChip(range, icon: Icons.date_range),
                    ),
                  ),
                SectionHeader('To do', count: open.length),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: GroupedBlock(
                    children: [
                      if (open.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 16,
                          ),
                          child: Text(
                            'All done. Nice work!',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      for (final item in open)
                        _TodoItemTile(listId: listId, item: item),
                    ],
                  ),
                ),
                if (done.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ExpansionTile(
                    key: PageStorageKey('todo-done-$listId'),
                    shape: const Border(),
                    collapsedShape: const Border(),
                    tilePadding: const EdgeInsets.fromLTRB(36, 0, 24, 0),
                    childrenPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: SectionHeader(
                      'Done',
                      count: done.length,
                      padding: EdgeInsets.zero,
                    ),
                    children: [
                      GroupedBlock(
                        children: [
                          for (final item in done)
                            _TodoItemTile(listId: listId, item: item),
                        ],
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

enum _ListAction { rename, clearDone, delete }

/// A to-do with a checkbox, notes, dates and its project and agent tags.
class _TodoItemTile extends ConsumerWidget {
  const _TodoItemTile({required this.listId, required this.item});

  final String listId;
  final TodoItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final projects = [
      for (final id in item.projectIds) ?ref.watch(projectProvider(id)),
    ];
    final agents = [
      for (final id in item.agentIds) ?ref.watch(agentProvider(id)),
    ];
    final task = ref.watch(taskForTodoProvider(item.id));
    final taskAgent = task?.agentId == null
        ? null
        : ref.watch(agentProvider(task!.agentId!));
    final taskVisual = task?.state.visual(context);
    final due = item.dueVisual(context);
    final range = item.startDate == null
        ? null
        : dateRange(item.startDate, item.dueDate);
    final chips = [
      if (task != null && taskVisual != null)
        InfoChip(
          [?taskAgent?.name, taskVisual.label].join(' · '),
          icon: taskVisual.icon,
          color: taskVisual.color,
        ),
      if (due != null) InfoChip(due.label, icon: due.icon, color: due.color),
      if (range != null) InfoChip(range, icon: Icons.date_range),
      if (item.done && item.completedAt != null)
        InfoChip(
          'Done ${timeAgo(item.completedAt!)}',
          icon: Icons.check,
          color: StatusColors.of(context).completed,
        ),
      for (final p in projects) InfoChip(p.name, icon: Icons.folder_outlined),
      for (final a in agents) InfoChip(a.name, icon: a.type.icon),
    ];

    return InkWell(
      onTap: () => showTodoItemSheet(context, listId: listId, itemId: item.id),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 20, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              semanticLabel: item.title,
              value: item.done,
              onChanged: (value) => ref
                  .read(backendProvider)
                  .updateTodoItem(listId, item.copyWith(done: value)),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: item.done ? muted : null,
                        decoration: item.done
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    if (item.note.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        item.note,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (chips.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(spacing: 6, runSpacing: 6, children: chips),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
