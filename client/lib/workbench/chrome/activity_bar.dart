import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../agent_avatar.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';

/// The strip at the left of the workbench: the files of the workspace at
/// hand, then the agents.
///
/// Picking an agent shows its workspaces and tasks in the sidebar and brings
/// one of its tasks in front. Picking the files shows the workspace of the
/// task at hand as a tree. A mark counts the tasks of an agent that wait for
/// the user.
class ActivityBar extends StatelessWidget {
  const ActivityBar({
    super.key,
    required this.agents,
    required this.selectedId,
    required this.onSelected,
    required this.onHome,
    this.allSelected = false,
    this.onShowAll,
    this.totalOpen = 0,
    this.totalWaiting = 0,
    this.filesSelected = false,
    this.onFiles,
    this.waiting = const {},
    this.open = const {},
  });

  static const width = 48.0;

  final List<MiniApp> agents;

  /// The mini app id of the agent whose tasks the sidebar shows.
  final String selectedId;
  final ValueChanged<MiniApp> onSelected;
  final VoidCallback onHome;

  /// Whether the sidebar shows the cross-agent task overview.
  final bool allSelected;
  final VoidCallback? onShowAll;
  final int totalOpen;
  final int totalWaiting;

  /// Whether the sidebar shows the files of the workspace at hand.
  final bool filesSelected;

  /// Asks it to; null where there is nothing to browse.
  final VoidCallback? onFiles;

  /// Tasks that wait for the user, by mini app id.
  final Map<String, int> waiting;

  /// How many tasks each agent has open, by mini app id.
  final Map<String, int> open;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: PanelFrame(
        right: true,
        child: Column(
          children: [
            const SizedBox(height: 6),
            if (onShowAll != null)
              Tooltip(
                message: AppStrings.current.t('workbench.allAgents'),
                waitDuration: const Duration(milliseconds: 500),
                child: _AllItem(
                  selected: allSelected,
                  open: totalOpen,
                  waiting: totalWaiting,
                  onTap: onShowAll!,
                ),
              ),
            Tooltip(
              message: AppStrings.current.t('workbench.files'),
              waitDuration: const Duration(milliseconds: 500),
              child: _FilesItem(selected: filesSelected, onTap: onFiles),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
              child: SizedBox(
                height: 1,
                child: ColoredBox(color: hairlineColor(context)),
              ),
            ),
            for (final agent in agents)
              _ActivityItem(
                agent: agent,
                selected: agent.id == selectedId,
                waiting: waiting[agent.id] ?? 0,
                open: open[agent.id] ?? 0,
                onTap: () => onSelected(agent),
              ),
            const Spacer(),
            _BarButton(
              icon: Icons.home_outlined,
              tooltip: AppStrings.current.t('sidebar.backHome'),
              onTap: onHome,
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// The cross-agent overview: every open task, with the count that needs the
/// user first and the total number of open tasks second.
class _AllItem extends StatelessWidget {
  const _AllItem({
    required this.selected,
    required this.open,
    required this.waiting,
    required this.onTap,
  });

  final bool selected;
  final int open;
  final int waiting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: ActivityBar.width,
      height: 48,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              if (selected)
                Positioned(
                  left: 0,
                  top: 12,
                  bottom: 12,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Center(
                child: Icon(
                  Icons.dashboard_customize_outlined,
                  size: 22,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
              if (waiting > 0)
                Positioned(
                  right: 6,
                  top: 5,
                  child: _Mark(
                    text: waiting > 9 ? '9+' : '$waiting',
                    color: AppColors.amber,
                  ),
                )
              else if (open > 0)
                Positioned(
                  right: 6,
                  bottom: 4,
                  child: _Mark(text: '$open', color: AppColors.teal),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way to the files of the workspace at hand: a line while the sidebar
/// shows them.
class _FilesItem extends StatelessWidget {
  const _FilesItem({required this.selected, required this.onTap});

  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: ActivityBar.width,
      height: 48,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              if (selected)
                Positioned(
                  left: 0,
                  top: 12,
                  bottom: 12,
                  child: Container(
                    width: 3,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Center(
                child: Icon(
                  selected ? Icons.folder_open_rounded : Icons.folder_outlined,
                  size: 22,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface.withValues(alpha: 0.7),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One agent in the bar: its avatar, a line while it is the one selected,
/// and a mark when something of its waits for the user.
class _ActivityItem extends StatelessWidget {
  const _ActivityItem({
    required this.agent,
    required this.selected,
    required this.waiting,
    required this.open,
    required this.onTap,
  });

  final MiniApp agent;
  final bool selected;
  final int waiting;

  /// Tasks the agent has open; more than one is shown as a small count.
  final int open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: agent.name,
      waitDuration: const Duration(milliseconds: 500),
      child: SizedBox(
        width: ActivityBar.width,
        height: 48,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Stack(
              children: [
                if (selected)
                  Positioned(
                    left: 0,
                    top: 12,
                    bottom: 12,
                    child: Container(
                      width: 3,
                      decoration: BoxDecoration(
                        color: AppColors.cyan,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                Center(child: AgentAvatar(agent: agent, size: 32)),
                if (waiting > 0)
                  Positioned(
                    right: 6,
                    top: 5,
                    child: _Mark(
                      text: waiting > 9 ? '9+' : '$waiting',
                      color: AppColors.amber,
                    ),
                  )
                else if (open > 1)
                  Positioned(
                    right: 6,
                    bottom: 4,
                    child: _Mark(text: '$open', color: AppColors.teal),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: Theme.of(context).brightness == Brightness.dark
              ? AppColors.inkSurface
              : AppColors.paper,
          width: 1.5,
        ),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 9,
          height: 1.1,
          fontWeight: FontWeight.w700,
          color: AppColors.ink,
        ),
      ),
    );
  }
}

/// A round button of the bar's own width.
class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      constraints: const BoxConstraints.tightFor(
        width: ActivityBar.width,
        height: 44,
      ),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
    );
  }
}
