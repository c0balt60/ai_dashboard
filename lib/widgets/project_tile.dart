import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../app/router.dart';
import '../data/models/models.dart';
import '../providers/backend_providers.dart';
import '../utils/time_format.dart';
import 'status/agent_avatar.dart';
import 'status/status_visuals.dart';

/// Row for a project, for use in a `GroupedBlock`: its agents, branch and latest test result.
/// Tapping opens the project dashboard unless [onTap] is given.
class ProjectTile extends ConsumerWidget {
  const ProjectTile(this.project, {super.key, this.onTap});

  final Project project;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final agents = ref.watch(agentsForProjectProvider(project.id));
    final run = project.latestTestRun;
    final runVisual = run?.status.visual(context);

    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return InkWell(
      onTap: onTap ?? () => context.push(AppRoutes.project(project.id)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                Icons.folder,
                size: 22,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    project.name,
                    style: theme.textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${project.branch} · ${timeAgo(project.lastActivity)}',
                    style: muted,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (agents.isEmpty)
                        Text('No agents', style: muted)
                      else
                        _AvatarStack(agents),
                      if (run != null && runVisual != null)
                        Text.rich(
                          TextSpan(
                            children: [
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Icon(
                                  runVisual.icon,
                                  size: 16,
                                  color: runVisual.color,
                                ),
                              ),
                              TextSpan(
                                text: run.failed > 0
                                    ? ' ${run.failed} failing'
                                    : ' ${run.passed} passed',
                              ),
                            ],
                          ),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: runVisual.color,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AvatarStack extends StatelessWidget {
  const _AvatarStack(this.agents);

  final List<Agent> agents;

  @override
  Widget build(BuildContext context) {
    const radius = 12.0;
    const step = radius * 1.6;
    final shown = agents.take(4).toList();
    return SizedBox(
      width: step * (shown.length - 1) + radius * 2 + 8,
      height: radius * 2 + 4,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * step,
              child: AgentAvatar(shown[i], radius: radius),
            ),
        ],
      ),
    );
  }
}
