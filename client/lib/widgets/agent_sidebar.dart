import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/workspace_selection.dart';
import '../services/agent_workspaces.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';

/// Wide-layout task rail: agent identity, new task, workspace/task catalog.
///
/// Collapses to a 64pt icon rail when the window is narrower; the caller
/// decides whether the expanded state is allowed at the current width.
class AgentSidebar extends StatelessWidget {
  const AgentSidebar({
    super.key,
    required this.agentName,
    required this.accentHex,
    required this.connected,
    required this.expanded,
    required this.canExpand,
    required this.index,
    required this.selection,
    required this.onToggle,
    required this.onBack,
    required this.onHome,
    required this.onNewTask,
    required this.onPickWorkspace,
    required this.onSelectWorkspace,
    required this.onSelectTask,
  });

  final String agentName;
  final String accentHex;
  final bool connected;
  final bool expanded;
  final bool canExpand;
  final AgentWorkspaceIndex? index;
  final WorkspaceSelection? selection;
  final VoidCallback onToggle;
  final VoidCallback onBack;
  final VoidCallback onHome;
  final VoidCallback onNewTask;
  final VoidCallback onPickWorkspace;
  final ValueChanged<AgentWorkspaceInfo> onSelectWorkspace;
  final void Function(AgentWorkspaceInfo workspace, AgentTaskInfo task)
  onSelectTask;

  static const expandedWidth = 264.0;
  static const compactWidth = 64.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final workspaces = index?.workspaces ?? const <AgentWorkspaceInfo>[];
    final current = selection;

    if (!expanded) {
      return Container(
        width: compactWidth,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.5),
          border: Border(
            right: BorderSide(
              color: theme.colorScheme.outline.withValues(alpha: 0.45),
            ),
          ),
        ),
        child: Column(
          children: [
            const SizedBox(height: 8),
            _RailButton(
              icon: Icons.arrow_back_ios_new_rounded,
              tooltip: s.t('common.back'),
              onPressed: onBack,
            ),
            if (canExpand)
              _RailButton(
                icon: Icons.chevron_right_rounded,
                tooltip: s.t('sidebar.expand'),
                onPressed: onToggle,
              ),
            _RailButton(
              icon: Icons.add_rounded,
              tooltip: s.t('sidebar.newTask'),
              onPressed: onNewTask,
            ),
            _RailButton(
              icon: Icons.folder_open_rounded,
              tooltip: s.t('workspace.chooseWorkspace'),
              onPressed: onPickWorkspace,
            ),
            Divider(
              height: 16,
              indent: 14,
              endIndent: 14,
              color: theme.colorScheme.outline.withValues(alpha: 0.3),
            ),
            Expanded(
              child: workspaces.isEmpty
                  ? const SizedBox.shrink()
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      itemCount: workspaces.length,
                      itemBuilder: (context, i) {
                        final workspace = workspaces[i];
                        final active = current?.cwd == workspace.cwd;
                        return Tooltip(
                          message: workspace.name,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Center(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(13),
                                onTap: () => onSelectWorkspace(workspace),
                                child: Container(
                                  width: 42,
                                  height: 42,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: active
                                        ? AppColors.cyan.withValues(alpha: 0.18)
                                        : theme
                                              .colorScheme
                                              .surfaceContainerHighest
                                              .withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(13),
                                    border: Border.all(
                                      color: active
                                          ? AppColors.cyan.withValues(
                                              alpha: 0.7,
                                            )
                                          : theme.colorScheme.outline
                                                .withValues(alpha: 0.3),
                                    ),
                                  ),
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Center(
                                        child: Text(
                                          workspace.name.isEmpty
                                              ? '?'
                                              : workspace.name.characters.first
                                                    .toUpperCase(),
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: active
                                                    ? AppColors.cyan
                                                    : theme
                                                          .colorScheme
                                                          .onSurface,
                                              ),
                                        ),
                                      ),
                                      if (workspace.sessionCount > 0)
                                        Positioned(
                                          right: -4,
                                          top: -4,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 1,
                                            ),
                                            decoration: BoxDecoration(
                                              color: theme.colorScheme.primary,
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                            ),
                                            child: Text(
                                              '${workspace.sessionCount}',
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                    fontSize: 9,
                                                    color: theme
                                                        .colorScheme
                                                        .onPrimary,
                                                  ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            _RailButton(
              icon: Icons.home_outlined,
              tooltip: s.t('sidebar.backHome'),
              onPressed: onHome,
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    }

    return Container(
      width: expandedWidth,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.5),
        border: Border(
          right: BorderSide(
            color: theme.colorScheme.outline.withValues(alpha: 0.45),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
            child: Row(
              children: [
                _RailButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  tooltip: s.t('common.back'),
                  onPressed: onBack,
                ),
                AppAvatar(name: agentName, accent: accentHex, size: 30),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        agentName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 3),
                      StatusPill(
                        label: connected
                            ? s.t('acp.connected')
                            : s.t('acp.disconnected'),
                        color: connected
                            ? AppColors.teal
                            : theme.colorScheme.outline,
                      ),
                    ],
                  ),
                ),
                _RailButton(
                  icon: Icons.chevron_left_rounded,
                  tooltip: s.t('sidebar.collapse'),
                  onPressed: onToggle,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: FilledButton.tonalIcon(
              onPressed: onNewTask,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(
                s.t('sidebar.newTask'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onPickWorkspace,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.4,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.colorScheme.outline.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_open_rounded,
                      size: 17,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        current?.workspaceName ??
                            s.t('workspace.chooseWorkspace'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium,
                      ),
                    ),
                    Icon(
                      Icons.unfold_more_rounded,
                      size: 16,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Divider(
            height: 17,
            color: theme.colorScheme.outline.withValues(alpha: 0.35),
          ),
          Expanded(
            child: workspaces.isEmpty
                ? _emptyCatalog(context)
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                    itemCount: workspaces.length,
                    itemBuilder: (context, index) => _WorkspaceSection(
                      workspace: workspaces[index],
                      selection: selection,
                      onSelectWorkspace: onSelectWorkspace,
                      onSelectTask: onSelectTask,
                    ),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
            child: TextButton.icon(
              onPressed: onHome,
              icon: const Icon(Icons.home_outlined, size: 18),
              label: Text(
                s.t('sidebar.backHome'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                alignment: Alignment.centerLeft,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyCatalog(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Text(
        selection == null ? s.t('sidebar.noTasks') : selection!.workspaceName,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
        ),
      ),
    );
  }
}

/// One workspace and its tasks. Tasks beyond the first fold stay hidden
/// until the user asks for them, so a long history does not push the other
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
    final onSelectWorkspace = widget.onSelectWorkspace;
    final onSelectTask = widget.onSelectTask;
    final tasks = workspace.sessions;
    // The task in use is never one of the hidden ones.
    final selectedHidden =
        tasks.length > _WorkspaceSection._fold &&
        tasks
            .skip(_WorkspaceSection._fold)
            .any((task) => task.id == selection?.sessionId);
    final expanded = _showAll || selectedHidden;
    final active = selection?.cwd == workspace.cwd;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => onSelectWorkspace(workspace),
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Row(
                children: [
                  Icon(
                    active ? Icons.folder_rounded : Icons.folder_outlined,
                    size: 16,
                    color: active
                        ? AppColors.cyan
                        : theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      workspace.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: active ? AppColors.cyan : null,
                      ),
                    ),
                  ),
                  Text(
                    '${workspace.sessionCount}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final task
              in expanded ? tasks : tasks.take(_WorkspaceSection._fold))
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => onSelectTask(workspace, task),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
                  decoration: BoxDecoration(
                    color: selection?.sessionId == task.id
                        ? theme.colorScheme.primary.withValues(alpha: 0.12)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Icon(
                          Icons.article_outlined,
                          size: 14,
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.4,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          task.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.3,
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.72,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (workspace.sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 20, top: 2, bottom: 4),
              child: Text(
                s.t('sidebar.noTasks'),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
                ),
              ),
            ),
          if (!expanded && tasks.length > _WorkspaceSection._fold)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: TextButton.icon(
                onPressed: () => setState(() => _showAll = true),
                icon: const Icon(Icons.unfold_more_rounded, size: 16),
                label: Text(
                  s.t('sidebar.showAll', args: {'count': tasks.length}),
                ),
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(36),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  alignment: Alignment.centerLeft,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      constraints: const BoxConstraints.tightFor(width: 44, height: 44),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
    );
  }
}
