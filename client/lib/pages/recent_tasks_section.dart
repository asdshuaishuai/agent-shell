import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../ui/app_widgets.dart';
import '../ui/design_tokens.dart';
import '../workbench/agent_avatar.dart';
import '../workbench/recent_tasks.dart';

/// The tasks the user had in front of them, most recent first: on the start
/// page, the way back into each of them.
///
/// A swipe takes one off the list; the task itself stays with its agent. On a
/// desktop, where nothing swipes, each row says so with a cross instead.
class RecentTasksSection extends StatelessWidget {
  const RecentTasksSection({
    super.key,
    required this.store,
    required this.agentOf,
    required this.onOpen,
  });

  final RecentTasksStore store;

  /// The agent a task was started of; null once it is gone from the app, and
  /// then the task is not listed either.
  final MiniApp? Function(String agentId) agentOf;
  final ValueChanged<RecentTask> onOpen;

  @override
  Widget build(BuildContext context) {
    // The list follows the store, whatever page it is on.
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => _list(context),
    );
  }

  Widget _list(BuildContext context) {
    final s = AppStrings.current;
    final tasks = [
      for (final task in store.tasks)
        if (agentOf(task.agentId) != null) task,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          label: s.t('home.recentTasks'),
          count: tasks.isEmpty ? null : '${tasks.length}',
        ),
        const SizedBox(height: 12),
        if (tasks.isEmpty)
          _NothingToPickUp()
        else
          for (final task in tasks)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _RecentTaskRow(
                task: task,
                agent: agentOf(task.agentId)!,
                onOpen: () => onOpen(task),
                onForget: () => store.forget(task),
              ),
            ),
      ],
    );
  }
}

class _NothingToPickUp extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(
                alpha: theme.brightness == Brightness.dark ? 0.18 : 0.09,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.history_rounded,
              size: 24,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.t('home.recentEmptyTitle'),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                Text(
                  s.t('home.recentEmptyBody'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecentTaskRow extends StatelessWidget {
  const _RecentTaskRow({
    required this.task,
    required this.agent,
    required this.onOpen,
    required this.onForget,
  });

  final RecentTask task;
  final MiniApp agent;
  final VoidCallback onOpen;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final touch = isTouchLayout(context);
    final quiet = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final row = SurfaceCard(
      onTap: onOpen,
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      child: Row(
        children: [
          AgentAvatar(agent: agent, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  task.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  task.workspaceName.isEmpty
                      ? agent.name
                      : '${agent.name} · ${task.workspaceName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: quiet),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _ago(task.lastUsed),
            style: theme.textTheme.labelSmall?.copyWith(color: quiet),
          ),
          if (!touch) ...[
            const SizedBox(width: 4),
            IconButton(
              tooltip: AppStrings.current.t('home.forgetTask'),
              icon: const Icon(Icons.close_rounded, size: 18),
              onPressed: onForget,
            ),
          ],
        ],
      ),
    );
    if (!touch) return row;
    return Dismissible(
      key: ValueKey('recent-${task.agentId}|${task.cwd}|${task.sessionId}'),
      direction: DismissDirection.endToStart,
      background: const _ForgetBackground(),
      onDismissed: (_) => onForget(),
      child: row,
    );
  }

  /// How long ago [when] was, as a few words.
  static String _ago(DateTime when) {
    final s = AppStrings.current;
    final gone = DateTime.now().difference(when);
    if (gone.inMinutes < 1) return s.t('home.justNow');
    if (gone.inHours < 1) {
      return s.t('home.minutesAgo', args: {'count': gone.inMinutes});
    }
    if (gone.inHours < 24) {
      return s.t('home.hoursAgo', args: {'count': gone.inHours});
    }
    return s.t('home.daysAgo', args: {'count': gone.inDays});
  }
}

/// What a row swiped aside shows: the task is only taken off this list, so
/// this is not the red of removing an app.
class _ForgetBackground extends StatelessWidget {
  const _ForgetBackground();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 24),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadii.card),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.close_rounded, color: theme.colorScheme.onSurface),
          const SizedBox(width: 8),
          // Said in as many words as the row has room for.
          Flexible(
            child: Text(
              AppStrings.current.t('home.forgetTask'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge,
            ),
          ),
        ],
      ),
    );
  }
}
