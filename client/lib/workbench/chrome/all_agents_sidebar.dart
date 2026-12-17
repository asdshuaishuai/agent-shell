import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../../ui/app_theme.dart';
import '../agent_avatar.dart';
import '../task_registry.dart';
import 'sidebar.dart';
import 'tab_state.dart';

/// Every open task in one place, grouped by what needs attention.
///
/// The agent strip filters the same list the activity bar shows. Keeping the
/// agent identity on each row makes a mixed fleet readable without opening
/// every conversation.
class AllAgentsSidebar extends StatelessWidget {
  const AllAgentsSidebar({
    super.key,
    required this.agents,
    required this.tasks,
    required this.activeTaskId,
    required this.onOpenTask,
    required this.onSelectAgent,
    required this.onNewTask,
  });

  final List<MiniApp> agents;
  final List<TaskEntry> tasks;
  final String? activeTaskId;
  final ValueChanged<TaskEntry> onOpenTask;
  final ValueChanged<MiniApp> onSelectAgent;
  final VoidCallback onNewTask;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final waiting = tasks
        .where((entry) => entry.controller.pendingApprovals.isNotEmpty)
        .toList(growable: false);
    final running = tasks
        .where(
          (entry) =>
              !entry.controller.pendingApprovals.isNotEmpty &&
              (entry.controller.busy || entry.controller.connecting),
        )
        .toList(growable: false);
    final waitingIds = waiting.map((entry) => entry.id).toSet();
    final runningIds = running.map((entry) => entry.id).toSet();
    final open = tasks
        .where(
          (entry) =>
              !waitingIds.contains(entry.id) && !runningIds.contains(entry.id),
        )
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  s.t('workbench.allAgents'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              Text(
                '${tasks.length}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
          child: FilledButton.tonalIcon(
            onPressed: onNewTask,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(s.t('sidebar.newTask')),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.centerLeft,
              visualDensity: VisualDensity.compact,
            ),
          ),
        ),
        if (agents.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final agent in agents)
                  _AgentFilter(
                    agent: agent,
                    count: tasks
                        .where((entry) => entry.controller.app.id == agent.id)
                        .length,
                    onTap: () => onSelectAgent(agent),
                  ),
              ],
            ),
          ),
        Expanded(
          child: tasks.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      s.t('sidebar.noTasks'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.5,
                        ),
                      ),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  children: [
                    if (waiting.isNotEmpty) ...[
                      SidebarCaption(label: s.t('workbench.needsYou')),
                      for (final entry in waiting)
                        _TaskRow(
                          entry: entry,
                          active: entry.id == activeTaskId,
                          onTap: () => onOpenTask(entry),
                        ),
                    ],
                    if (running.isNotEmpty) ...[
                      SidebarCaption(label: s.t('workbench.running')),
                      for (final entry in running)
                        _TaskRow(
                          entry: entry,
                          active: entry.id == activeTaskId,
                          onTap: () => onOpenTask(entry),
                        ),
                    ],
                    if (open.isNotEmpty) ...[
                      SidebarCaption(label: s.t('workbench.openTasks')),
                      for (final entry in open)
                        _TaskRow(
                          entry: entry,
                          active: entry.id == activeTaskId,
                          onTap: () => onOpenTask(entry),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _AgentFilter extends StatelessWidget {
  const _AgentFilter({
    required this.agent,
    required this.count,
    required this.onTap,
  });

  final MiniApp agent;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ActionChip(
      onPressed: onTap,
      avatar: AgentAvatar(agent: agent, size: 18),
      label: Text(
        count == 0 ? agent.name : '${agent.name} · $count',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall,
      ),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}

class _TaskRow extends StatelessWidget {
  const _TaskRow({
    required this.entry,
    required this.active,
    required this.onTap,
  });

  final TaskEntry entry;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = entry.controller;
    final state = tabStateOf(controller);
    final color = switch (state) {
      TabState.waiting || TabState.paused => AppColors.amber,
      TabState.failed => theme.colorScheme.error,
      TabState.busy || TabState.connecting => AppColors.cyan,
      TabState.idle => AppColors.teal,
    };
    final selection = controller.selection;
    final detail = [
      controller.app.name,
      if (selection?.workspaceName.isNotEmpty ?? false)
        selection!.workspaceName,
    ].join(' · ');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? theme.colorScheme.primary.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              AgentAvatar(agent: controller.app, size: 24),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (state == TabState.busy || state == TabState.connecting)
                const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 1.5),
                )
              else
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
