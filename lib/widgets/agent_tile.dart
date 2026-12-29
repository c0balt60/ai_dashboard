import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../app/router.dart';
import '../data/models/models.dart';
import '../providers/backend_providers.dart';
import '../utils/time_format.dart';
import 'status/agent_avatar.dart';
import 'status/status_badge.dart';
import 'status/status_visuals.dart';

/// Row for an agent, for use in a `GroupedBlock`: avatar, status, project/folder and current
/// activity. Tapping opens the agent chat unless [onTap] is given: its chat
/// for [projectId] when set, otherwise its latest chat.
class AgentTile extends ConsumerWidget {
  const AgentTile(this.agent, {super.key, this.onTap, this.projectId});

  final Agent agent;
  final VoidCallback? onTap;
  final String? projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final project = agent.projectId == null
        ? null
        : ref.watch(projectProvider(agent.projectId!));
    final otherProjects = agent.projectIds
        .where((id) => id != agent.projectId)
        .length;

    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return InkWell(
      onTap:
          onTap ??
          () => context.push(AppRoutes.agent(agent.id, projectId: projectId)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AgentAvatar(agent, radius: 22),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    agent.name,
                    style: theme.textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    agent.model == null && agent.activeModel == null
                        ? agent.type.label
                        : '${agent.type.label} · '
                              '${describeModel(agent, ref.watch(agentOptionsProvider(agent.id)))}',
                    style: muted,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    agent.activity,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  // Wraps instead of squeezing the texts at large sizes.
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      StatusBadge(agent.status.visual(context)),
                      Text(
                        [
                          if (project != null)
                            otherProjects > 0
                                ? '${project.name} +$otherProjects'
                                : project.name
                          else if (otherProjects > 0)
                            '$otherProjects project${otherProjects == 1 ? '' : 's'}'
                          else
                            'Unassigned',
                          ?agent.branch,
                          timeAgo(agent.lastActive),
                        ].join(' · '),
                        style: muted,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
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
