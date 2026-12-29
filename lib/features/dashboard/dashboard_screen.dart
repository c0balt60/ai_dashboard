import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../data/backend/http_backend.dart';
import '../../data/models/models.dart';
import '../../providers/backend_providers.dart';
import '../../providers/settings_provider.dart';
import '../../utils/time_format.dart';
import '../../widgets/agent_tile.dart';
import '../../widgets/common.dart';
import '../../widgets/layout.dart';
import '../../widgets/page.dart';
import '../../widgets/project_tile.dart';
import '../../widgets/prompt_bar.dart';
import '../../widgets/status/status_visuals.dart';

final _pingProvider = FutureProvider.autoDispose<Duration>(
  (ref) => ref.watch(backendProvider).ping(),
);

/// Home tab: agents that need the owner, connection status, what is running,
/// stats, weekly throughput and recent projects, with a docked bar to prompt
/// any agent.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = <AsyncValue<Object?>>[
      ref.watch(agentsProvider),
      ref.watch(projectsProvider),
      ref.watch(tasksProvider),
    ].where((v) => v.value == null).firstOrNull;

    return AppPage(
      title: 'Dashboard',
      actions: [
        IconButton(
          icon: const Icon(Icons.add),
          tooltip: 'New task',
          onPressed: () => context.push(AppRoutes.newTask()),
        ),
        PopupMenuButton<String>(
          tooltip: 'More',
          onSelected: (route) => context.go(route),
          itemBuilder: (_) => const [
            PopupMenuItem(value: AppRoutes.settings, child: Text('Settings')),
          ],
        ),
      ],
      onRefresh: () => ref.refresh(_pingProvider.future),
      bottomBar: const _PromptBar(),
      slivers: [
        if (pending != null)
          SliverFillRemaining(
            hasScrollBody: false,
            child: AsyncValueView(
              pending,
              data: (_) => const SizedBox.shrink(),
            ),
          )
        else
          SliverList.list(
            children: const [
              _NeedsAttention(),
              SizedBox(height: 12),
              _Padded(GroupedBlock(children: [_ConnectionRow()])),
              _ActiveAgents(),
              SizedBox(height: 12),
              _Padded(_StatsGrid()),
              _ChartAndActivity(),
              _RecentProjects(),
            ],
          ),
      ],
    );
  }
}

class _Padded extends StatelessWidget {
  const _Padded(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: child,
  );
}

/// Agents with an open question, then those that failed. Takes no space when
/// there are none.
class _NeedsAttention extends ConsumerWidget {
  const _NeedsAttention();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agents = ref.watch(agentsProvider).value ?? const [];
    final needy = [
      ...agents.where((a) => a.status == AgentStatus.waiting),
      ...agents.where((a) => a.status == AgentStatus.failed),
    ];
    if (needy.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader('Needs attention', count: needy.length),
        _Padded(
          GroupedBlock(
            grid: true,
            children: [for (final a in needy) AgentTile(a)],
          ),
        ),
      ],
    );
  }
}

/// The PC link and its latest ping; tapping re-pings.
class _ConnectionRow extends ConsumerWidget {
  const _ConnectionRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = StatusColors.of(context);
    final ping = ref.watch(_pingProvider);
    final isServer =
        ref.watch(settingsProvider.select((s) => s.connectionMode)) ==
        ConnectionMode.server;
    final link = isServer
        ? ref.watch(connectionStatusProvider).value ??
              ConnectionStatus.connecting
        : null;

    final (pingLabel, pingColor) = switch (ping) {
      AsyncValue(hasError: true) => ('Ping failed', colors.failed),
      AsyncValue(value: final latency?) => (
        '${latency.inMilliseconds} ms',
        latency.inMilliseconds < 100 ? colors.completed : colors.waiting,
      ),
      _ => ('Pinging…', colors.idle),
    };
    final linkVisual = link?.visual(context);
    final state = linkVisual?.label ?? 'Demo data';
    final color = link == null || link == ConnectionStatus.connected
        ? pingColor
        : linkVisual!.color;

    return Semantics(
      button: true,
      label: 'Main PC · $state. $pingLabel. Tap to ping again.',
      excludeSemantics: true,
      onTap: () => ref.invalidate(_pingProvider),
      child: InkWell(
        onTap: ping.isLoading ? null : () => ref.invalidate(_pingProvider),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: [
              Icon(Icons.desktop_windows, color: color),
              const SizedBox(width: 16),
              Expanded(
                // The ping drops below the name when both don't fit.
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Main PC', style: theme.textTheme.titleMedium),
                        Text(
                          state,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      pingLabel,
                      style: theme.textTheme.labelLarge?.copyWith(color: color),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SizedBox.square(
                dimension: 20,
                child: ping.isLoading
                    ? const CircularProgressIndicator(strokeWidth: 2)
                    : Icon(
                        Icons.refresh,
                        size: 20,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatsGrid extends ConsumerWidget {
  const _StatsGrid();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(dashboardStatsProvider);
    final colors = StatusColors.of(context);
    final rate = stats.testPassRate;

    return ResponsiveGrid(
      // One column at large text, so captions aren't cut off.
      minItemWidth: math.max(150, MediaQuery.textScalerOf(context).scale(120)),
      maxColumns: 4,
      children: [
        StatTile(
          icon: Icons.smart_toy,
          label: 'Active agents',
          value: '${stats.activeAgents} of ${stats.totalAgents}',
          caption: 'running now',
          color: colors.running,
          onTap: () => context.go(AppRoutes.agents),
        ),
        StatTile(
          icon: Icons.bolt,
          label: 'Running tasks',
          value: '${stats.runningTasks}',
          caption: '+${stats.queuedTasks} queued',
          color: colors.waiting,
          onTap: () => context.go(AppRoutes.tasks),
        ),
        StatTile(
          icon: Icons.science,
          label: 'Test pass rate',
          value: rate == null ? '–' : '${(rate * 100).round()}%',
          caption: 'latest runs',
          color: switch (rate) {
            null => colors.idle,
            >= 0.95 => colors.completed,
            >= 0.8 => colors.waiting,
            _ => colors.failed,
          },
          onTap: () => context.go(AppRoutes.projects),
        ),
        StatTile(
          icon: Icons.task_alt,
          label: 'Done in 24h',
          value: '${stats.completedLast24h}',
          caption: 'tasks completed',
          color: colors.completed,
          onTap: () => context.go(AppRoutes.tasks),
        ),
      ],
    );
  }
}

/// Weekly chart and recent activity: stacked on phones, side by side (top
/// aligned, no intrinsic sizing) once two 420dp columns fit.
class _ChartAndActivity extends StatelessWidget {
  const _ChartAndActivity();

  static const _minColumnWidth = 420.0;
  static const _gap = 12.0;
  static const _headerPadding = EdgeInsets.fromLTRB(20, 24, 0, 8);

  @override
  Widget build(BuildContext context) {
    return _Padded(
      LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _minColumnWidth * 2 + _gap;
          if (!wide) {
            return const Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _WeeklyChart(headerPadding: _headerPadding),
                _RecentActivity(headerPadding: _headerPadding),
              ],
            );
          }
          return const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _WeeklyChart(
                  headerPadding: _headerPadding,
                  barAreaHeight: 180,
                ),
              ),
              SizedBox(width: _gap),
              Expanded(child: _RecentActivity(headerPadding: _headerPadding)),
            ],
          );
        },
      ),
    );
  }
}

class _WeeklyChart extends ConsumerWidget {
  const _WeeklyChart({required this.headerPadding, this.barAreaHeight = 96});

  final EdgeInsetsGeometry headerPadding;
  final double barAreaHeight;

  static const _dayLetters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perDay = ref.watch(dashboardStatsProvider).completedPerDay;
    final now = DateTime.now();
    final days = [
      for (var i = 0; i < perDay.length; i++)
        DateTime(now.year, now.month, now.day - (perDay.length - 1 - i)),
    ];
    final maxCount = perDay.fold(0, (a, b) => a > b ? a : b);
    final total = perDay.fold(0, (a, b) => a + b);
    final letters = [for (final d in days) _dayLetters[d.weekday - 1]];
    final summary = [
      for (var i = 0; i < days.length; i++) '${letters[i]} ${perDay[i]}',
    ].join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Completed this week',
          count: total,
          padding: headerPadding,
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
            child: Semantics(
              label: 'Tasks completed per day: $summary',
              child: ExcludeSemantics(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < perDay.length; i++)
                      Expanded(
                        child: _Bar(
                          count: perDay[i],
                          // Empty days still get a stub so the baseline reads.
                          height: maxCount == 0
                              ? 6
                              : (perDay[i] / maxCount * barAreaHeight).clamp(
                                  6,
                                  barAreaHeight,
                                ),
                          day: letters[i],
                          highlighted: i == perDay.length - 1,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.count,
    required this.height,
    required this.day,
    required this.highlighted,
  });

  final int count;
  final double height;
  final String day;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$count',
          style: theme.textTheme.labelSmall?.copyWith(
            color: highlighted
                ? scheme.primary
                : count == 0
                ? scheme.outline
                : scheme.onSurfaceVariant,
            fontWeight: highlighted ? FontWeight.w700 : null,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: 24,
          height: height,
          decoration: BoxDecoration(
            color: highlighted
                ? scheme.primary
                : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          day,
          style: theme.textTheme.labelMedium?.copyWith(
            color: highlighted ? scheme.primary : scheme.onSurfaceVariant,
            fontWeight: highlighted ? FontWeight.w700 : null,
          ),
        ),
      ],
    );
  }
}

class _ActiveAgents extends ConsumerWidget {
  const _ActiveAgents();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final agents = ref.watch(agentsProvider).value ?? const [];
    final busy = agents.where((a) => a.status == AgentStatus.running).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Active agents',
          count: busy.length,
          actionLabel: 'See all',
          onAction: () => context.go(AppRoutes.agents),
        ),
        if (busy.isEmpty)
          const EmptyState(
            icon: Icons.bedtime_outlined,
            message: 'No agents are running right now.',
          )
        else
          _Padded(
            GroupedBlock(
              grid: true,
              children: [for (final a in busy) AgentTile(a)],
            ),
          ),
      ],
    );
  }
}

class _RecentProjects extends ConsumerWidget {
  const _RecentProjects();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = [...?ref.watch(projectsProvider).value]
      ..sort((a, b) => b.lastActivity.compareTo(a.lastActivity));
    final recent = projects.take(3).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          'Recent projects',
          actionLabel: 'See all',
          onAction: () => context.go(AppRoutes.projects),
        ),
        if (recent.isEmpty)
          const EmptyState(
            icon: Icons.folder_off_outlined,
            message: 'No projects yet.',
          )
        else
          _Padded(
            GroupedBlock(
              grid: true,
              children: [for (final p in recent) ProjectTile(p)],
            ),
          ),
      ],
    );
  }
}

class _RecentActivity extends ConsumerWidget {
  const _RecentActivity({required this.headerPadding});

  final EdgeInsetsGeometry headerPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = ref.watch(recentActivityProvider).take(6).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader('Recent activity', padding: headerPadding),
        if (activity.isEmpty)
          const EmptyState(
            icon: Icons.history,
            message: 'Nothing has happened yet.',
          )
        else
          GroupedBlock(
            children: [
              for (final item in activity)
                _ActivityRow(project: item.project, entry: item.entry),
            ],
          ),
      ],
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.project, required this.entry});

  final Project project;
  final LogEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visual = entry.level.visual(context);
    return ListTile(
      onTap: () => context.push(AppRoutes.project(project.id)),
      leading: Icon(
        visual.icon,
        color: visual.color,
        size: entry.level == LogLevel.info ? 12 : 20,
        semanticLabel: visual.label,
      ),
      minLeadingWidth: 24,
      title: Text(entry.message, maxLines: 3, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${project.name} · ${timeAgo(entry.at)}',
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Docked "Ask an agent…" bar that opens a full chat with
/// [defaultChatAgentProvider]'s agent.
class _PromptBar extends ConsumerWidget {
  const _PromptBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    void open() {
      final agent = ref.read(defaultChatAgentProvider);
      if (agent == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('No agents are running on your PC.')),
          );
        return;
      }
      context.push(AppRoutes.agent(agent.id));
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ContentWidth(
        maxWidth: 720,
        child: Semantics(
          button: true,
          label: 'Ask an agent',
          excludeSemantics: true,
          onTap: open,
          child: PromptBarFrame(
            onTap: open,
            child: Row(
              children: [
                const AiOrb(size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Ask an agent…',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  tooltip: 'Ask an agent',
                  onPressed: open,
                  icon: const Icon(Icons.arrow_upward),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
