import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
    this.leading,
    this.state = TabState.idle,
    this.detail,
    this.hint,
  });

  final String id;
  final String title;
  final IconData icon;
  final Widget? leading;
  final TabState state;

  /// The whole of what the title shortens, for the tooltip.
  final String? detail;

  /// A last line for the tooltip: what else can be asked of the tab.
  final String? hint;
}

/// The tabs along the top of the workbench's main area, one per open task.
///
/// What goes on in a task that is not in front shows on its tab: that it is
/// running, that it waits for the user, or that it gave up its session. A
/// second tab can be on screen beside the one in front; it is marked as such.
class WorkbenchTabStrip extends StatelessWidget {
  const WorkbenchTabStrip({
    super.key,
    required this.tabs,
    required this.activeId,
    required this.onSelect,
    required this.onClose,
    this.besideId,
    this.onSelectBeside,
    this.trailing,
  });

  static const height = 38.0;

  final List<TabItem> tabs;

  /// The tab in front; null when there is none.
  final String? activeId;

  /// The tab on screen beside the one in front; null when there is none.
  final String? besideId;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;

  /// Asks for a tab to be shown beside the one in front. Null where two do
  /// not fit.
  final ValueChanged<String>? onSelectBeside;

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
                                  beside: tab.id == besideId,
                                  onSelect: () => onSelect(tab.id),
                                  onSelectBeside: onSelectBeside == null
                                      ? null
                                      : () => onSelectBeside!(tab.id),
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

class _Tab extends StatefulWidget {
  const _Tab({
    required this.item,
    required this.active,
    required this.beside,
    required this.onSelect,
    required this.onSelectBeside,
    required this.onClose,
  });

  final TabItem item;

  /// In front, under the strip.
  final bool active;

  /// On screen beside the one in front.
  final bool beside;
  final VoidCallback onSelect;
  final VoidCallback? onSelectBeside;
  final VoidCallback onClose;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  /// The click that asked for the tab to go beside the one in front. It is
  /// not also a click on the tab, which would bring it in front.
  bool _taken = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final item = widget.item;
    final line = BorderSide(color: hairlineColor(context));
    final foreground = theme.colorScheme.onSurface;
    final hint = tabMarkHint(item.state);
    final onScreen = widget.active || widget.beside;
    // In front whole; beside, a shade softer; behind, as the strip it sits on.
    final text = widget.active
        ? foreground
        : foreground.withValues(alpha: widget.beside ? 0.85 : 0.7);
    final mark = widget.active
        ? theme.colorScheme.primary
        : foreground.withValues(alpha: widget.beside ? 0.8 : 0.55);
    return Tooltip(
      message: [
        hint == null ? (item.detail ?? item.title) : '${item.title}\n$hint',
        ?item.hint,
      ].join('\n'),
      waitDuration: const Duration(milliseconds: 600),
      child: Listener(
        // The middle button closes a tab, as it does in desktop editors. The
        // option key on a click shows the tab beside the one in front.
        onPointerDown: (event) {
          if (event.kind != PointerDeviceKind.mouse) return;
          if (event.buttons == kMiddleMouseButton) {
            widget.onClose();
            return;
          }
          if (event.buttons == kPrimaryMouseButton &&
              HardwareKeyboard.instance.isAltPressed &&
              widget.onSelectBeside != null) {
            _taken = true;
            widget.onSelectBeside!();
          }
        },
        // After the click it held back was sorted out, whichever way it went.
        onPointerUp: (_) => _letGo(),
        onPointerCancel: (_) => _letGo(),
        child: Material(
          color: widget.active
              ? editorColor(context)
              : widget.beside
              ? Color.alphaBlend(
                  editorColor(context).withValues(alpha: 0.6),
                  panelColor(context),
                )
              : Colors.transparent,
          child: InkWell(
            onTap: () {
              if (_taken) return;
              widget.onSelect();
            },
            child: Container(
              height: WorkbenchTabStrip.height,
              padding: const EdgeInsets.fromLTRB(10, 0, 2, 0),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: widget.active
                        ? AppColors.cyan
                        : widget.beside
                        ? AppColors.cyan.withValues(alpha: 0.45)
                        : Colors.transparent,
                    width: 2,
                  ),
                  right: line,
                  // What is on screen is part of what it names: no line below.
                  bottom: onScreen ? BorderSide.none : line,
                ),
              ),
              child: Row(
                children: [
                  item.leading ?? Icon(item.icon, size: 15, color: mark),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: text,
                        fontWeight: widget.active
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  tabMark(item.state, theme.colorScheme.error),
                  _CloseButton(active: onScreen, onClose: widget.onClose),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _letGo() {
    if (!_taken) return;
    // The click on the tab is still to come, after the pointer is let go of.
    scheduleMicrotask(() => _taken = false);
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
