import 'package:flutter/material.dart';

import '../models/subagent.dart';
import '../ui/app_theme.dart';
import 'subagent_detail.dart';

/// Collapsed subagent column pinned to the right edge of the chat.
///
/// The rail only presents state and delegates opening to the page: wide
/// layouts focus the matching card in the workspace pane, phones open the
/// right-side secondary window.
class SubagentRail extends StatelessWidget {
  const SubagentRail({
    super.key,
    required this.subagents,
    required this.onSelect,
    this.compact = false,
  });

  final List<SubagentInfo> subagents;
  final ValueChanged<SubagentInfo> onSelect;

  /// Phones get a narrow status rail so the chat text is not covered.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (subagents.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final visible = subagents.take(compact ? 4 : 3).toList(growable: false);
    final hidden = subagents.length - visible.length;
    if (compact) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final subagent in visible)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Tooltip(
                message: subagent.title,
                child: Material(
                  color: theme.colorScheme.surface.withValues(alpha: 0.96),
                  elevation: 3,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => onSelect(subagent),
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(
                        subagentIcon(subagent.status),
                        size: 18,
                        color: subagentColor(subagent.status),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (hidden > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '+$hidden',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: AppColors.cyan,
                ),
              ),
            ),
        ],
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final subagent in visible)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: theme.colorScheme.surface.withValues(alpha: 0.96),
                elevation: 3,
                shadowColor: Colors.black26,
                shape: StadiumBorder(
                  side: BorderSide(
                    color: theme.colorScheme.outline.withValues(alpha: 0.6),
                  ),
                ),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => onSelect(subagent),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 36),
                    padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          subagentIcon(subagent.status),
                          size: 15,
                          color: subagentColor(subagent.status),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            subagent.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (hidden > 0)
            Material(
              color: theme.colorScheme.surface.withValues(alpha: 0.96),
              elevation: 2,
              shape: const StadiumBorder(),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Text(
                  '+$hidden',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: AppColors.cyan,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
