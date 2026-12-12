import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../services/acp_session.dart' show formatTokenCount;
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import 'tab_state.dart';

/// The line under the workbench: how the task in front is doing, what it has
/// left of its context, where it is working, and on which model.
class WorkbenchStatusBar extends StatelessWidget {
  const WorkbenchStatusBar({
    super.key,
    required this.state,
    required this.agentName,
    this.workspace,
    this.model,
    this.contextLeft,
    this.waiting = 0,
    this.onUsage,
    this.onModel,
    this.onWaiting,
  });

  static const height = 24.0;

  final TabState state;
  final String agentName;

  /// Where the task is working: its workspace, or its task when the agent
  /// has such a thing.
  final String? workspace;

  /// The model the task runs on, as the agent names it; null while the agent
  /// has not said, or has none to choose.
  final String? model;

  /// Tokens left of the agent's context, once the agent has said.
  final int? contextLeft;

  /// Tasks that wait for the user, the one in front included.
  final int waiting;
  final VoidCallback? onUsage;

  /// Opens the model and settings of the task.
  final VoidCallback? onModel;
  final VoidCallback? onWaiting;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final shown = tabStateLabel(context, state);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final style = theme.textTheme.labelSmall?.copyWith(
      fontSize: 11,
      height: 1.2,
    );
    Widget item(String text, {Color? color, VoidCallback? onTap}) =>
        _StatusItem(
          onTap: onTap,
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style?.copyWith(color: color ?? muted),
          ),
        );
    final workspace = this.workspace;

    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: panelColorDark(context),
        border: Border(top: BorderSide(color: hairlineColor(context))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final room = constraints.maxWidth;
          // How the task is doing is said whole. What it has left of its
          // context needs room for itself and for where the task works;
          // where it works gives way first, and is what is let go of last.
          // The model needs room for itself and both of those.
          final withContext = contextLeft != null && room >= 520;
          final withModel = model != null && room >= 680;
          return Row(
            children: [
              _StatusItem(
                onTap: onWaiting,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (shown.spinning)
                      const SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(strokeWidth: 1.4),
                      )
                    else
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: shown.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                    const SizedBox(width: 6),
                    Text(
                      shown.label,
                      maxLines: 1,
                      style: style?.copyWith(color: shown.color),
                    ),
                  ],
                ),
              ),
              // The state says it already when the task in front is the
              // only one that waits.
              if (waiting > 0 && !(waiting == 1 && state == TabState.waiting))
                item(
                  s.t('workbench.waitingMany', args: {'count': waiting}),
                  color: AppColors.amber,
                  onTap: onWaiting,
                ),
              if (withContext)
                item(
                  '${s.t('usage.remaining')} '
                  '${formatTokenCount(contextLeft!)}',
                  onTap: onUsage,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (workspace != null)
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 0),
                          child: item(workspace),
                        ),
                      ),
                    if (workspace != null) const SizedBox(width: 10),
                    if (withModel) ...[
                      _StatusItem(
                        onTap: onModel,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.memory_rounded,
                              size: 12,
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              model!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.75,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    item(
                      agentName,
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.75,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _StatusItem extends StatelessWidget {
  const _StatusItem({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: child,
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }
}
