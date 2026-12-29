import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../data/models/models.dart';
import '../../providers/backend_providers.dart';
import '../status/agent_avatar.dart';
import '../status/status_badge.dart';
import '../status/status_visuals.dart';
import 'app_sheet.dart';

/// Lets the user pick the projects an agent belongs to, and the one it works
/// in right now: its folder and optionally a task. Any of [agentId],
/// [projectId] and [taskId] can be preselected. Only changing the projects
/// leaves the agent running; changing where it works restarts it there.
Future<void> showAssignAgentSheet(
  BuildContext context, {
  String? agentId,
  String? projectId,
  String? taskId,
}) {
  return showAppSheet<void>(
    context: context,
    builder: (context) => _AssignAgentSheet(
      agentId: agentId,
      projectId: projectId,
      taskId: taskId,
    ),
  );
}

class _AssignAgentSheet extends ConsumerStatefulWidget {
  const _AssignAgentSheet({this.agentId, this.projectId, this.taskId});

  final String? agentId;
  final String? projectId;
  final String? taskId;

  @override
  ConsumerState<_AssignAgentSheet> createState() => _AssignAgentSheetState();
}

class _AssignAgentSheetState extends ConsumerState<_AssignAgentSheet> {
  /// Dropdown value standing in for "no task", since a null item value would
  /// render as the hint rather than as a selected entry.
  static const _noTask = '';

  final _folder = TextEditingController();
  String? _agentId;
  String? _projectId;
  String? _taskId;
  var _memberIds = <String>{};
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _agentId = widget.agentId;
    _taskId = widget.taskId;
    final agent = _agentId == null ? null : ref.read(agentProvider(_agentId!));
    final task = _taskId == null ? null : ref.read(taskProvider(_taskId!));
    _projectId = widget.projectId ?? task?.projectId ?? agent?.projectId;
    _memberIds = {...?agent?.projectIds, ?_projectId};
    _resetFolder(agent);
  }

  @override
  void dispose() {
    _folder.dispose();
    super.dispose();
  }

  /// The agent's own folder when it already works in the chosen project,
  /// else the project's.
  void _resetFolder(Agent? agent) {
    final project = _projectId == null
        ? null
        : ref.read(projectProvider(_projectId!));
    final workingDir = agent?.projectId == _projectId
        ? agent?.workingDir
        : null;
    _folder.text = workingDir ?? project?.path ?? '';
  }

  void _selectAgent(String? id) {
    setState(() {
      _agentId = id;
      final agent = id == null ? null : ref.read(agentProvider(id));
      _memberIds = {...?agent?.projectIds, ?_projectId};
      _resetFolder(agent);
    });
  }

  void _selectProject(Project project) {
    setState(() {
      _projectId = project.id;
      _memberIds.add(project.id);
      _folder.text = project.path;
      final task = _taskId == null ? null : ref.read(taskProvider(_taskId!));
      if (task?.projectId != project.id) _taskId = null;
    });
  }

  void _toggleMember(String projectId, bool member) {
    setState(() {
      if (member) {
        _memberIds.add(projectId);
        return;
      }
      _memberIds.remove(projectId);
      if (_projectId == projectId) {
        _projectId = _memberIds.firstOrNull;
        _taskId = null;
        _resetFolder(
          _agentId == null ? null : ref.read(agentProvider(_agentId!)),
        );
      }
    });
  }

  Future<void> _save(Agent agent, Project? project) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final backend = ref.read(backendProvider);
    final folder = _folder.text.trim();
    setState(() => _submitting = true);
    if (!_sameMembers(agent)) {
      await backend.setAgentProjects(agent.id, [..._memberIds]);
    }
    final target =
        project != null &&
            (project.id != agent.projectId ||
                folder != agent.workingDir ||
                _taskId != null)
        ? project
        : null;
    if (target != null) {
      await backend.assignAgent(
        agent.id,
        projectId: target.id,
        workingDir: folder,
        taskId: _taskId,
      );
    }
    if (mounted) navigator.pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          target != null
              ? '${agent.name} assigned to ${target.name}'
              : '${agent.name} is in ${_memberIds.length} '
                    'project${_memberIds.length == 1 ? '' : 's'}',
        ),
      ),
    );
  }

  bool _sameMembers(Agent agent) =>
      _memberIds.length == agent.projectIds.length &&
      _memberIds.containsAll(agent.projectIds);

  /// Free agents first, busy ones last, so the likely pick is on top.
  static int _rank(AgentStatus status) => switch (status) {
    AgentStatus.idle || AgentStatus.completed => 0,
    AgentStatus.waiting => 1,
    AgentStatus.failed => 2,
    AgentStatus.running => 3,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final agents = [...ref.watch(agentsProvider).value ?? const <Agent>[]]
      ..sort((a, b) => _rank(a.status).compareTo(_rank(b.status)));
    final projects = ref.watch(projectsProvider).value ?? const <Project>[];
    final tasks = ref.watch(tasksProvider).value ?? const <AgentTask>[];

    final agent = agents.where((a) => a.id == _agentId).firstOrNull;
    final project = projects.where((p) => p.id == _projectId).firstOrNull;
    final taskOptions = [
      for (final t in tasks)
        if (t.projectId == _projectId &&
            (t.state == TaskState.backlog ||
                t.state == TaskState.waiting ||
                t.id == _taskId))
          t,
    ];
    final taskValue = taskOptions.any((t) => t.id == _taskId)
        ? _taskId!
        : _noTask;
    final members = [
      for (final p in projects)
        if (_memberIds.contains(p.id)) p,
    ];
    final currentTaskId = agent?.currentTaskId;
    final moves =
        project != null &&
        (project.id != agent?.projectId ||
            _folder.text.trim() != agent?.workingDir ||
            _taskId != null);
    final pausesCurrentTask =
        moves && currentTaskId != null && currentTaskId != _taskId;
    final canAssign =
        agent != null &&
        (project == null || _folder.text.trim().isNotEmpty) &&
        !_submitting;
    final label = theme.textTheme.labelLarge?.copyWith(
      color: scheme.onSurfaceVariant,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetHeader(
                widget.agentId != null && agent != null
                    ? 'Assign ${agent.name}'
                    : 'Assign agent',
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              const SizedBox(height: 8),
              // A plain Card would vanish on the card-colored sheet.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Material(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(blockRadius),
                  clipBehavior: Clip.antiAlias,
                  child: widget.agentId == null
                      ? _AgentPicker(
                          agents: agents,
                          selectedId: _agentId,
                          onChanged: _selectAgent,
                        )
                      : agent == null
                      ? null
                      : ListTile(
                          leading: AgentAvatar(agent, radius: 18),
                          title: Text(agent.type.label),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                agent.activity,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              StatusBadge(agent.status.visual(context)),
                            ],
                          ),
                        ),
                ),
              ),
              if (pausesCurrentTask)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Text(
                    'Its current task will be paused and moved back to waiting.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Projects', style: label),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final p in projects)
                          FilterChip(
                            avatar: Icon(
                              _memberIds.contains(p.id)
                                  ? Icons.check
                                  : Icons.folder_outlined,
                              size: 18,
                              color: _memberIds.contains(p.id)
                                  ? scheme.onInverseSurface
                                  : scheme.onSurfaceVariant,
                            ),
                            label: Text(
                              p.name,
                              softWrap: true,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            selected: _memberIds.contains(p.id),
                            onSelected: (on) => _toggleMember(p.id, on),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      // Rebuilt when the choices change so the value always
                      // matches an item.
                      key: ValueKey('${_memberIds.join(',')}|$_projectId'),
                      initialValue: project?.id,
                      isExpanded: true,
                      isDense: false,
                      itemHeight: null,
                      decoration: const InputDecoration(
                        labelText: 'Work in now',
                        prefixIcon: Icon(Icons.folder),
                      ),
                      hint: Text(
                        members.isEmpty
                            ? 'Pick a project above first'
                            : 'Keep its current folder',
                        maxLines: 2,
                      ),
                      items: [
                        for (final p in members)
                          DropdownMenuItem(
                            value: p.id,
                            child: Text(
                              p.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) {
                        final picked = projects
                            .where((p) => p.id == id)
                            .firstOrNull;
                        if (picked != null) _selectProject(picked);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _folder,
                      enabled: project != null,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontFamily: 'monospace',
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Working folder',
                        helperText: 'Folder on your PC the agent works in',
                        helperMaxLines: 3,
                        prefixIcon: Icon(Icons.folder_open),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      // Rebuilt per project so the value always matches an item.
                      key: ValueKey(_projectId),
                      initialValue: taskValue,
                      isExpanded: true,
                      isDense: false,
                      itemHeight: null,
                      decoration: const InputDecoration(
                        labelText: 'Task (optional)',
                        prefixIcon: Icon(Icons.checklist),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: _noTask,
                          child: Text('No task'),
                        ),
                        for (final t in taskOptions)
                          DropdownMenuItem(
                            value: t.id,
                            child: Text(
                              t.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: project == null
                          ? null
                          : (id) => setState(
                              () => _taskId = id == _noTask ? null : id,
                            ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                      ),
                      onPressed: canAssign ? () => _save(agent, project) : null,
                      icon: _submitting
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check),
                      label: Text(moves ? 'Assign' : 'Save'),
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

class _AgentPicker extends StatelessWidget {
  const _AgentPicker({
    required this.agents,
    required this.selectedId,
    required this.onChanged,
  });

  final List<Agent> agents;
  final String? selectedId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    return RadioGroup<String>(
      groupValue: selectedId,
      onChanged: onChanged,
      child: Column(
        children: [
          for (final a in agents)
            RadioListTile<String>(
              value: a.id,
              controlAffinity: ListTileControlAffinity.trailing,
              secondary: AgentAvatar(a, radius: 18),
              title: Text(a.name),
              subtitle: Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusBadge(a.status.visual(context), dense: true),
                  Text(a.type.label),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
