import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import 'tab_state.dart';

/// One tab of the workbench: a task's conversation, or a file's change.
class TabItem {
  const TabItem({
    required this.id,
    required this.title,
    required this.icon,
    this.state = TabState.idle,
    this.detail,
  });

  final String id;
  final String title;
  final IconData icon;
  final TabState state;

  /// The whole of what the title shortens, for the tooltip.
  final String? detail;
}

/// The tabs along the top of the workbench's main area, one per open task.
///
/// What goes on in a task that is not in front shows on its tab: that it is
/// running, that it waits for the user, or that it gave up its session.
class WorkbenchTabStrip extends StatelessWidget {
  const WorkbenchTabStrip({
    super.key,
    required this.tabs,
    required this.activeId,
    required this.onSelect,
    required this.onClose,
    this.trailing,
  });

  static const height = 38.0;

  final List<TabItem> tabs;

  /// The tab in front; null when there is none.
  final String? activeId;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;

  /// What follows the tabs: buttons for the workbench around them.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(color: hairlineColor(context));
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: panelColor(context),
        border: Border(bottom: line),
      ),
      child: Row(
        children: [
          Expanded(
            child: tabs.isEmpty
                ? const SizedBox.shrink()
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final width = (constraints.maxWidth / tabs.length)
                          .clamp(132.0, 380.0)
                          .toDouble();
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final tab in tabs)
                              SizedBox(
                                width: width,
                                child: _Tab(
                                  item: tab,
                                  active: tab.id == activeId,
                                  onSelect: () => onSelect(tab.id),
                                  onClose: () => onClose(tab.id),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// How a tab marks its task. Waiting for the user comes first: it is what
/// the user has to act on.
Widget tabMark(TabState state, Color idle) => switch (state) {
  TabState.busy || TabState.connecting => const SizedBox(
    width: 12,
    height: 12,
    child: CircularProgressIndicator(strokeWidth: 1.6),
  ),
  TabState.waiting => Icon(
    Icons.priority_high_rounded,
    size: 16,
    color: AppColors.amber,
  ),
  TabState.paused => Icon(
    Icons.pause_circle_outline_rounded,
    size: 16,
    color: AppColors.amber,
  ),
  TabState.failed => Icon(Icons.error_outline, size: 16, color: idle),
  TabState.idle => const SizedBox.shrink(),
};

/// What the mark on a tab means, for its tooltip.
String? tabMarkHint(TabState state) {
  final s = AppStrings.current;
  return switch (state) {
    TabState.waiting => s.t('workbench.waitingHint'),
    TabState.paused => s.t('workbench.pausedHint'),
    _ => null,
  };
}

class _Tab extends StatelessWidget {
  const _Tab({
    required this.item,
    required this.active,
    required this.onSelect,
    required this.onClose,
  });

  final TabItem item;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final line = BorderSide(color: hairlineColor(context));
    final foreground = theme.colorScheme.onSurface;
    final hint = tabMarkHint(item.state);
    return Tooltip(
      message: hint == null
          ? (item.detail ?? item.title)
          : '${item.title}\n$hint',
      waitDuration: const Duration(milliseconds: 600),
      child: Listener(
        // The middle button closes a tab, as it does in desktop editors.
        onPointerDown: (event) {
          if (event.kind == PointerDeviceKind.mouse &&
              event.buttons == kMiddleMouseButton) {
            onClose();
          }
        },
        child: Material(
          color: active ? editorColor(context) : Colors.transparent,
          child: InkWell(
            onTap: onSelect,
            child: Container(
              height: WorkbenchTabStrip.height,
              padding: const EdgeInsets.fromLTRB(10, 0, 2, 0),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: active ? AppColors.cyan : Colors.transparent,
                    width: 2,
                  ),
                  right: line,
                  // The tab in front is part of what it names: no line below.
                  bottom: active ? BorderSide.none : line,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    item.icon,
                    size: 15,
                    color: active
                        ? theme.colorScheme.primary
                        : foreground.withValues(alpha: 0.55),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: active
                            ? foreground
                            : foreground.withValues(alpha: 0.7),
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),
                  tabMark(item.state, theme.colorScheme.error),
                  _CloseButton(active: active, onClose: onClose),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.active, required this.onClose});

  final bool active;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: AppStrings.current.t('common.close'),
      onPressed: onClose,
      icon: const Icon(Icons.close_rounded, size: 16),
      color: theme.colorScheme.onSurface.withValues(alpha: active ? 0.8 : 0.45),
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      splashRadius: 16,
    );
  }
}
