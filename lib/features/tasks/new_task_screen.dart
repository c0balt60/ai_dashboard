import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../data/models/models.dart';
import '../../providers/backend_providers.dart';
import '../../widgets/attachments.dart';
import '../../widgets/common.dart';
import '../../widgets/composer.dart';
import '../../widgets/layout.dart';
import '../../widgets/page.dart';
import '../../widgets/prompt_bar.dart';
import '../../widgets/sheets/app_sheet.dart';
import '../../widgets/status/agent_avatar.dart';
import '../../widgets/status/status_badge.dart';
import '../../widgets/status/status_visuals.dart';

const _maxWidth = 820.0;

/// Full-screen, assistant-style page for creating a task: describe the work
/// in the composer, add optional notes, and pick its project and optional
/// agent from the dropdown buttons inside it. The description becomes the
/// task's title; the agent gets both, plus any attached files. It can be prefilled, e.g. when handing
/// off one of the user's to-dos, which then stays linked to the task.
class NewTaskScreen extends ConsumerStatefulWidget {
  const NewTaskScreen({
    super.key,
    this.projectId,
    this.title,
    this.notes,
    this.agentId,
    this.todo,
  });

  /// Preselected project; defaults to the most recently active one.
  final String? projectId;
  final String? title;
  final String? notes;
  final String? agentId;
  final TodoLink? todo;

  @override
  ConsumerState<NewTaskScreen> createState() => _NewTaskScreenState();
}

class _NewTaskScreenState extends ConsumerState<NewTaskScreen> {
  static const _templates = [
    ('Fix a bug', 'Fix the bug where '),
    ('Add a feature', 'Add '),
    ('Write tests', 'Write tests for '),
    ('Refactor', 'Refactor '),
    ('Update docs', 'Update the docs for '),
  ];

  late final _description = TextEditingController(text: widget.title);
  late final _notes = TextEditingController(text: widget.notes);
  late final _focus = FocusNode(
    onKeyEvent: submitOnEnter(_description, _create),
  );
  late String? _projectId = widget.projectId;
  late String? _agentId = widget.agentId;
  final _files = <FileUpload>[];
  bool _submitting = false;

  @override
  void dispose() {
    _description.dispose();
    _notes.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _hasDraft =>
      _description.text.trim() != (widget.title ?? '').trim() ||
      _notes.text.trim() != (widget.notes ?? '').trim() ||
      _files.isNotEmpty;

  Future<void> _confirmLeave() async {
    // The page closes by itself once the task is created.
    if (_submitting) return;
    final leave = await confirmAction(
      context,
      title: 'Discard this task?',
      message: 'What you wrote and attached is lost.',
      action: 'Discard',
    );
    if (!leave || !mounted) return;
    context.canPop() ? context.pop() : context.go(AppRoutes.tasks);
  }

  Project? _selectedProject(List<Project> projects) =>
      projects.where((p) => p.id == _projectId).firstOrNull ??
      projects.fold<Project?>(
        null,
        (best, p) => best == null || p.lastActivity.isAfter(best.lastActivity)
            ? p
            : best,
      );

  void _fill(String text) {
    _description.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// Proposes a task from the selected project's state, e.g. its failing
  /// tests.
  void _suggest() {
    final project = _selectedProject(ref.read(projectsProvider).value ?? []);
    final run = project?.latestTestRun;
    _fill(switch (run) {
      TestRun(failed: > 0) =>
        'Fix the ${run.failed} failing tests in ${run.suite}',
      null => 'Set up a test suite covering the main flows',
      _ => 'Review the latest changes and clean up anything risky',
    });
  }

  Future<void> _create() async {
    final title = _description.text.trim();
    final project = _selectedProject(ref.read(projectsProvider).value ?? []);
    if (title.isEmpty || project == null || _submitting) return;
    final agent = _agentId == null ? null : ref.read(agentProvider(_agentId!));
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _submitting = true);
    try {
      await ref
          .read(backendProvider)
          .createTask(
            title,
            project.id,
            agentId: agent?.id,
            description: _notes.text.trim(),
            todo: widget.todo,
            files: _files,
          );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
    if (!mounted) return;
    // Opened from a deep link there is nothing to pop back to.
    context.canPop() ? context.pop() : context.go(AppRoutes.tasks);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          agent == null
              ? 'Task added to the backlog'
              : 'Task queued for ${agent.name}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final projectsAsync = ref.watch(projectsProvider);
    final projects = projectsAsync.value ?? const <Project>[];
    final agents = ref.watch(agentsProvider).value ?? const <Agent>[];
    final project = _selectedProject(projects);
    final agent = agents.where((a) => a.id == _agentId).firstOrNull;
    final outcome = (agent == null ? TaskState.backlog : TaskState.waiting)
        .visual(context);
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final visibleHeight = media.size.height - keyboard;
    final toolbar = math.max(64.0, media.textScaler.scale(20) * 1.4 + 16);
    final condensed = keyboard > 0 || visibleHeight < 600;

    final page = AppPage(
      title: 'New task',
      slivers: [
        if (projectsAsync.value == null)
          SliverToBoxAdapter(
            child: AsyncValueView(
              projectsAsync,
              data: (_) => const SizedBox.shrink(),
            ),
          )
        else
          SliverToBoxAdapter(
            child: _Intro(
              hasProjects: projects.isNotEmpty,
              agent: agent,
              outcome: outcome,
              fromTodo: widget.todo != null,
            ),
          ),
      ],
      bottomBar: _Composer(
        // A tall header needs its share of the page too.
        maxHeight: math.max(
          0,
          math.min(
            visibleHeight - media.padding.vertical - toolbar,
            condensed ? double.infinity : visibleHeight * 0.55,
          ),
        ),
        controller: _description,
        notesController: _notes,
        focusNode: _focus,
        projects: projects,
        agents: agents,
        project: project,
        agent: agent,
        onProject: (id) => setState(() => _projectId = id),
        onAgent: (id) => setState(() => _agentId = id),
        files: _files,
        onAttach: (files) => setState(() => _files.addAll(files)),
        onRemoveFile: (i) => setState(() => _files.removeAt(i)),
        templates: _templates,
        showChips: keyboard == 0,
        canCreate: project != null && !_submitting,
        submitting: _submitting,
        onTemplate: _fill,
        onSuggest: _suggest,
        onCreate: _create,
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([_description, _notes]),
      builder: (context, child) => PopScope(
        canPop: !_hasDraft && !_submitting,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _confirmLeave();
        },
        child: child!,
      ),
      child: page,
    );
  }
}

/// Greeting and what will happen to the task, centered on wide screens.
class _Intro extends StatelessWidget {
  const _Intro({
    required this.hasProjects,
    required this.agent,
    required this.outcome,
    required this.fromTodo,
  });

  final bool hasProjects;
  final Agent? agent;
  final StatusVisual outcome;
  final bool fromTodo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return ContentWidth(
      maxWidth: _maxWidth,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Align(
              alignment: AlignmentDirectional.centerStart,
              child: AiOrb(),
            ),
            const SizedBox(height: 16),
            const PromptGreeting('What should your agents work on next?'),
            const SizedBox(height: 16),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: StatusBadge(outcome),
            ),
            const SizedBox(height: 8),
            Text(
              !hasProjects
                  ? 'Add a project folder on your PC first.'
                  : agent == null
                  ? 'Describe the task below and pick its project and agent '
                        'under it. Without an agent it waits in the backlog.'
                  : 'Queued for ${agent!.name}. It starts as soon as the '
                        'agent is free.',
              style: muted,
            ),
            if (fromTodo && hasProjects) ...[
              const SizedBox(height: 12),
              Text(
                'Made from one of your to-dos. The agent gets its title and '
                'notes, and the to-do is ticked off when the task completes.',
                style: muted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Composer pill that opens a dropdown menu of options,
/// for the pickers inside the composer card.
class _PickerButton extends StatelessWidget {
  const _PickerButton({
    required this.tooltip,
    required this.leading,
    required this.label,
    required this.menuChildren,
  });

  final String tooltip;
  final Widget leading;
  final String label;
  final List<Widget> menuChildren;

  @override
  Widget build(BuildContext context) => MenuAnchor(
    menuChildren: menuChildren,
    builder: (context, controller, _) => ComposerPill(
      label,
      tooltip: tooltip,
      leading: leading,
      onPressed: () =>
          controller.isOpen ? controller.close() : controller.open(),
    ),
  );
}

/// Small muted heading inside a picker menu.
class _MenuHeader extends StatelessWidget {
  const _MenuHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Text(
        label,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Template chips above the description card. The card holds the
/// description, a smaller notes field, and one row of controls: attach, the
/// project and agent pickers and the Create button.
class _Composer extends StatelessWidget {
  const _Composer({
    required this.maxHeight,
    required this.controller,
    required this.notesController,
    required this.focusNode,
    required this.projects,
    required this.agents,
    required this.project,
    required this.agent,
    required this.onProject,
    required this.onAgent,
    required this.files,
    required this.onAttach,
    required this.onRemoveFile,
    required this.templates,
    required this.showChips,
    required this.canCreate,
    required this.submitting,
    required this.onTemplate,
    required this.onSuggest,
    required this.onCreate,
  });

  final double maxHeight;
  final TextEditingController controller;
  final TextEditingController notesController;
  final FocusNode focusNode;
  final List<Project> projects;
  final List<Agent> agents;
  final Project? project;
  final Agent? agent;
  final ValueChanged<String> onProject;
  final ValueChanged<String?> onAgent;
  final List<FileUpload> files;
  final ValueChanged<List<FileUpload>> onAttach;
  final ValueChanged<int> onRemoveFile;
  final List<(String, String)> templates;
  final bool showChips;
  final bool canCreate;
  final bool submitting;
  final ValueChanged<String> onTemplate;
  final VoidCallback onSuggest;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final chipLabel = theme.textTheme.titleSmall?.copyWith(
      color: scheme.onSurface,
    );
    Widget? check(bool selected) =>
        selected ? Icon(Icons.check, size: 18, color: scheme.primary) : null;

    final projectPicker = _PickerButton(
      tooltip: 'Choose project',
      leading: const Icon(Icons.folder_outlined, size: 18),
      label: project?.name ?? 'No project',
      menuChildren: [
        const _MenuHeader('Project'),
        for (final p in projects)
          MenuItemButton(
            leadingIcon: const Icon(Icons.folder_outlined),
            trailingIcon: check(p.id == project?.id),
            onPressed: () => onProject(p.id),
            child: Text(p.name),
          ),
      ],
    );

    final agentPicker = _PickerButton(
      tooltip: 'Choose agent',
      leading: agent == null
          ? const Icon(Icons.inbox_outlined, size: 18)
          : Icon(agent!.type.icon, size: 18),
      label: agent?.name ?? 'Backlog',
      menuChildren: [
        const _MenuHeader('Agent'),
        MenuItemButton(
          leadingIcon: const Icon(Icons.inbox_outlined),
          trailingIcon: check(agent == null),
          onPressed: () => onAgent(null),
          child: const Text('Backlog · no agent'),
        ),
        for (final a in agents)
          MenuItemButton(
            leadingIcon: AgentAvatar(a, radius: 10),
            trailingIcon:
                check(a.id == agent?.id) ??
                Text(
                  a.status.visual(context).label,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: a.status.visual(context).color,
                  ),
                ),
            onPressed: () => onAgent(a.id),
            child: Text(a.name),
          ),
      ],
    );

    // Room kept for the picker row, so that only the fields scroll. When even
    // that doesn't fit (landscape with the keyboard), everything scrolls.
    final reserved = 56 + MediaQuery.textScalerOf(context).scale(48);

    return FileDropTarget(
      onFiles: onAttach,
      child: ContentWidth(
        maxWidth: _maxWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(
            reverse: true,
            padding: const EdgeInsets.only(top: 4, bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showChips) ...[
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        ActionChip(
                          tooltip: 'Suggest a task',
                          padding: const EdgeInsets.all(10),
                          label: Icon(
                            Icons.auto_awesome_outlined,
                            size: 20,
                            color: scheme.onSurface,
                          ),
                          onPressed: onSuggest,
                        ),
                        for (final (label, starter) in templates)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: ActionChip(
                              padding: const EdgeInsets.all(10),
                              label: Text(label, style: chipLabel),
                              onPressed: () => onTemplate(starter),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: PromptBarFrame(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: math.max(96, maxHeight - reserved),
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (files.isNotEmpty)
                                  PendingAttachments(
                                    files,
                                    onRemove: onRemoveFile,
                                  ),
                                TextField(
                                  controller: controller,
                                  focusNode: focusNode,
                                  minLines: 2,
                                  maxLines: 6,
                                  keyboardType: TextInputType.multiline,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  style: theme.textTheme.bodyLarge,
                                  decoration: const InputDecoration(
                                    hintText: 'Describe the task…',
                                    hintMaxLines: 3,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    contentPadding: EdgeInsets.fromLTRB(
                                      12,
                                      10,
                                      12,
                                      6,
                                    ),
                                  ),
                                ),
                                TextField(
                                  controller: notesController,
                                  minLines: 1,
                                  maxLines: 4,
                                  keyboardType: TextInputType.multiline,
                                  textCapitalization:
                                      TextCapitalization.sentences,
                                  style: theme.textTheme.bodyMedium,
                                  decoration: InputDecoration(
                                    hintText: 'Notes for the agent (optional)',
                                    hintMaxLines: 3,
                                    prefixIcon: Icon(
                                      Icons.notes,
                                      size: 18,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    prefixIconConstraints: const BoxConstraints(
                                      minWidth: 36,
                                      minHeight: 36,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    contentPadding: const EdgeInsets.fromLTRB(
                                      0,
                                      8,
                                      12,
                                      8,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            AttachButton(icon: Icons.add, onFiles: onAttach),
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(child: projectPicker),
                                  Flexible(child: agentPicker),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            ValueListenableBuilder(
                              valueListenable: controller,
                              builder: (context, value, _) => IconButton.filled(
                                tooltip: enterSubmitsPrompt
                                    ? 'Create task (Enter)'
                                    : 'Create task',
                                onPressed:
                                    canCreate && value.text.trim().isNotEmpty
                                    ? onCreate
                                    : null,
                                icon: submitting
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.arrow_upward),
                              ),
                            ),
                          ],
                        ),
                      ],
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
}
