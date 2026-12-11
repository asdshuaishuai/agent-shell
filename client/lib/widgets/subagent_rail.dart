import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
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
    this.onShowAll,
    this.compact = false,
  });

  final List<SubagentInfo> subagents;
  final ValueChanged<SubagentInfo> onSelect;

  /// Asks for the subagents the rail left out behind its "+N" chip.
  final VoidCallback? onShowAll;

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
                      width: 44,
                      height: 44,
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
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _showAllChip(theme, hidden),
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
          if (hidden > 0) _showAllChip(theme, hidden),
        ],
      ),
    );
  }

  /// The "+N" chip: how many subagents are left out, and the way to reach
  /// them. Compact keeps the 44pt target of the circles above it.
  Widget _showAllChip(ThemeData theme, int hidden) {
    final surface = theme.colorScheme.surface.withValues(alpha: 0.96);
    final label = Text(
      '+$hidden',
      maxLines: 1,
      style: theme.textTheme.labelSmall?.copyWith(color: AppColors.cyan),
    );
    return Tooltip(
      message: onShowAll == null
          ? null
          : AppStrings.current.t('subagent.showAll', args: {'count': hidden}),
      child: Material(
        color: surface,
        elevation: compact ? 3 : 2,
        shape: compact
            ? const CircleBorder()
            : StadiumBorder(
                side: BorderSide(
                  color: theme.colorScheme.outline.withValues(alpha: 0.6),
                ),
              ),
        child: InkWell(
          customBorder: compact ? const CircleBorder() : const StadiumBorder(),
          onTap: onShowAll,
          child: compact
              ? SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: FittedBox(fit: BoxFit.scaleDown, child: label),
                    ),
                  ),
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 36),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: label,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
