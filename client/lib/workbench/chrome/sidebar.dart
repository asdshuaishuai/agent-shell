import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../../models/workspace_selection.dart';
import '../../services/agent_workspaces.dart';
import '../agent_avatar.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../task_registry.dart';

/// The workspaces and tasks of one agent, beside the conversation.
///
/// The tasks the workbench has open come first, so the sidebar is also the
/// list of tabs. Under them is what the agent remembers: every workspace, and
/// the tasks in each.
class WorkbenchSidebar extends StatelessWidget {
  const WorkbenchSidebar({
    super.key,
    required this.agent,
    required this.openTasks,
    required this.activeTaskId,
    required this.selection,
    required this.index,
    required this.loading,
    required this.onNewTask,
    required this.onOpenTask,
    required this.onSelectWorkspace,
    required this.onSelectTask,
    this.onPickWorkspace,
  });

  final MiniApp agent;

  /// The open tasks of [agent], in tab order.
  final List<TaskEntry> openTasks;

  /// The task in front, when it is one of [openTasks].
  final String? activeTaskId;

  /// The workspace and task of the conversation in front.
  final WorkspaceSelection? selection;

  /// What the agent remembers; null while it is not known.
  final AgentWorkspaceIndex? index;
  final bool loading;

  final VoidCallback onNewTask;
  final ValueChanged<TaskEntry> onOpenTask;
  final ValueChanged<AgentWorkspaceInfo> onSelectWorkspace;
  final void Function(AgentWorkspaceInfo workspace, AgentTaskInfo task)
  onSelectTask;

  /// Asks for a workspace outside the list; null when the agent has none.
  final VoidCallback? onPickWorkspace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final touch = isTouchLayout(context);
    final workspaces = index?.workspaces ?? const <AgentWorkspaceInfo>[];
    final openTasks = this.openTasks;
    final pick = onPickWorkspace;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 4),
          child: Row(
            children: [
              AgentAvatar(agent: agent, size: 26),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  agent.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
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
            label: Text(
              s.t('sidebar.newTask'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            style: FilledButton.styleFrom(
              minimumSize: Size.fromHeight(touch ? 44 : 34),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.centerLeft,
              tapTargetSize: touch
                  ? MaterialTapTargetSize.padded
                  : MaterialTapTargetSize.shrinkWrap,
              visualDensity: touch
                  ? VisualDensity.standard
                  : VisualDensity.compact,
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            children: [
              if (openTasks.isNotEmpty) ...[
                SidebarCaption(label: s.t('workbench.openTasks')),
                for (final entry in openTasks)
                  OpenTaskRow(
                    entry: entry,
                    active: entry.id == activeTaskId,
                    onTap: () => onOpenTask(entry),
                  ),
                const SizedBox(height: 8),
              ],
              SidebarCaption(
                label: s.t('workspace.title'),
                // The workspaces are listed right under this; the way to one
                // the agent does not remember yet is a button, not a row
                // that would name the workspace a second time.
                trailing: pick == null
                    ? null
                    : _PickButton(
                        tooltip: s.t('workspace.chooseWorkspace'),
                        onTap: pick,
                      ),
              ),
              if (loading)
                const _ReadingRow()
              else if (workspaces.isEmpty && index != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Text(
                    s.t('sidebar.noTasks'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
                )
              else
                for (final workspace in workspaces)
                  _WorkspaceSection(
                    workspace: workspace,
                    selection: selection,
                    onSelectWorkspace: onSelectWorkspace,
                    onSelectTask: onSelectTask,
                  ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The small title above a group of rows.
class SidebarCaption extends StatelessWidget {
  const SidebarCaption({super.key, required this.label, this.trailing});

  final String label;

  /// A small way to do something about the group, at the end of its title.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
      letterSpacing: 0.3,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 6, 2),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                label.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// An open task of the sidebar: how it is doing, and its title.
class OpenTaskRow extends StatelessWidget {
  const OpenTaskRow({
    super.key,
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
    final waiting = controller.pendingApprovals.isNotEmpty;
    return SidebarRow(
      icon: Icons.chat_bubble_outline_rounded,
      label: entry.title,
      active: active,
      mark: waiting
          ? Icons.priority_high_rounded
          : controller.suspended
          ? Icons.pause_circle_outline_rounded
          : controller.error != null
          ? Icons.error_outline
          : controller.busy || controller.connecting
          ? Icons.pending_rounded
          : null,
      // A task that waits for the user says so, even while its turn runs.
      spinning: !waiting && (controller.busy || controller.connecting),
      markColor: waiting
          ? AppColors.amber
          : controller.error != null
          ? theme.colorScheme.error
          : AppColors.cyan,
      onTap: onTap,
    );
  }
}

/// The small button at the end of a caption.
class _PickButton extends StatelessWidget {
  const _PickButton({required this.tooltip, required this.onTap});

  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: const Icon(Icons.create_new_folder_outlined, size: 16),
      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
      constraints: const BoxConstraints.tightFor(width: 28, height: 28),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
    );
  }
}

/// Says the workspaces are being asked for.
class _ReadingRow extends StatelessWidget {
  const _ReadingRow();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
      child: Row(
        children: [
          const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(strokeWidth: 1.6),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              AppStrings.current.t('workbench.loadingWorkspaces'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One line of the sidebar.
class SidebarRow extends StatelessWidget {
  const SidebarRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.hint = false,
    this.mark,
    this.spinning = false,
    this.markColor,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  /// Drawn as a way to do something, not as something that is.
  final bool hint;

  /// What is going on with the row's task.
  final IconData? mark;
  final bool spinning;
  final Color? markColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(
            minHeight: isTouchLayout(context) ? 44 : 32,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: active
                ? theme.colorScheme.primary.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              if (spinning)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                )
              else
                Icon(
                  mark ?? icon,
                  size: mark == null ? 16 : 15,
                  color: mark != null
                      ? markColor
                      : active
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface.withValues(alpha: 0.5),
                ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: (theme.textTheme.bodySmall ?? const TextStyle())
                      .copyWith(
                        height: 1.3,
                        color: hint
                            ? theme.colorScheme.onSurface.withValues(alpha: 0.6)
                            : null,
                        fontWeight: active ? FontWeight.w600 : null,
                      ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// One workspace and its tasks. Tasks beyond the first fold stay hidden until
/// the user asks for them, so a long history does not push the other
/// workspaces out of sight.
class _WorkspaceSection extends StatefulWidget {
  const _WorkspaceSection({
    required this.workspace,
    required this.selection,
    required this.onSelectWorkspace,
    required this.onSelectTask,
  });

  final AgentWorkspaceInfo workspace;
  final WorkspaceSelection? selection;
  final ValueChanged<AgentWorkspaceInfo> onSelectWorkspace;
  final void Function(AgentWorkspaceInfo workspace, AgentTaskInfo task)
  onSelectTask;

  static const _fold = 12;

  @override
  State<_WorkspaceSection> createState() => _WorkspaceSectionState();
}

class _WorkspaceSectionState extends State<_WorkspaceSection> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final workspace = widget.workspace;
    final selection = widget.selection;
    final tasks = workspace.sessions;
    // The task in use is never one of the hidden ones.
    final selectedHidden =
        tasks.length > _WorkspaceSection._fold &&
        tasks
            .skip(_WorkspaceSection._fold)
            .any((task) => task.id == selection?.sessionId);
    final expanded = _showAll || selectedHidden;
    final inWorkspace = selection?.cwd == workspace.cwd;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidebarRow(
          icon: inWorkspace ? Icons.folder_rounded : Icons.folder_outlined,
          label: workspace.name,
          onTap: () => widget.onSelectWorkspace(workspace),
          trailing: Text(
            '${workspace.sessionCount}',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ),
        for (final task
            in expanded ? tasks : tasks.take(_WorkspaceSection._fold))
          Padding(
            padding: const EdgeInsets.only(left: 14),
            child: SidebarRow(
              icon: Icons.article_outlined,
              label: task.title,
              active:
                  inWorkspace &&
                  selection?.sessionId == task.id &&
                  !selection!.isNewTask,
              onTap: () => widget.onSelectTask(workspace, task),
            ),
          ),
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 2, 10, 4),
            child: Text(
              s.t('sidebar.noTasks'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
              ),
            ),
          ),
        if (!expanded && tasks.length > _WorkspaceSection._fold)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _showAll = true),
              icon: const Icon(Icons.unfold_more_rounded, size: 16),
              label: Text(
                s.t('sidebar.showAll', args: {'count': tasks.length}),
              ),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
      ],
    );
  }
}
