import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../task_registry.dart';
import '../workbench_actions.dart';
import '../workbench_controller.dart';

/// What a command is about, as the palette and the menu bar group them.
enum WorkbenchCommandGroup { task, view, go }

/// One thing a key, the palette or the menu bar can make the workbench do.
///
/// The three are fed from one list, so nothing can be reached by a key that
/// the palette does not offer.
class WorkbenchCommand {
  const WorkbenchCommand(
    this.id,
    this.label,
    this.group, {
    this.detail,
    this.shortcut,
    this.run,
  });

  /// Stable, whatever the language: "new-task", "toggle-sidebar", or "tab:"
  /// and the id of the tab it goes to.
  final String id;
  final String label;

  /// What tells the command apart from its like, such as the agent of a
  /// task.
  final String? detail;
  final WorkbenchCommandGroup group;

  /// The key that runs it, as the menu bar shows it.
  final SingleActivator? shortcut;

  /// Null while there is nothing for the command to do.
  final VoidCallback? run;
}

const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
];

/// How a key is written: the arrows as signs, the rest as they are named.
String _written(LogicalKeyboardKey key) => switch (key) {
  LogicalKeyboardKey.arrowLeft => '←',
  LogicalKeyboardKey.arrowUp => '↑',
  LogicalKeyboardKey.arrowRight => '→',
  LogicalKeyboardKey.arrowDown => '↓',
  LogicalKeyboardKey.enter => '⏎',
  LogicalKeyboardKey.escape => '⎋',
  _ => key.keyLabel.isEmpty ? key.debugName ?? '' : key.keyLabel,
};

bool get _apple =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// The key a command is given: Command on Apple's systems, Control
/// elsewhere.
SingleActivator commandKey(LogicalKeyboardKey key, {bool shift = false}) =>
    SingleActivator(key, meta: _apple, control: !_apple, shift: shift);

/// The key that brings the tab after the one in front, or the one before it.
SingleActivator tabKey({required bool forward}) => SingleActivator(
  forward ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft,
  meta: _apple,
  alt: _apple,
  control: !_apple,
);

/// The key of a command as it is written: "⌘K" on a Mac, "Ctrl+K" elsewhere.
String shortcutLabel(SingleActivator shortcut) {
  final modifiers = [
    if (shortcut.control) _apple ? '⌃' : 'Ctrl+',
    if (shortcut.alt) _apple ? '⌥' : 'Alt+',
    if (shortcut.shift) _apple ? '⇧' : 'Shift+',
    if (shortcut.meta) _apple ? '⌘' : 'Meta+',
  ];
  return '${modifiers.join()}${_written(shortcut.trigger)}';
}

/// Every command the workbench has right now, in the order the palette lists
/// them: what can be done to the task in front, then how the workbench is
/// laid out (a desk only), then a way to each tab.
List<WorkbenchCommand> workbenchCommands(
  WorkbenchController workbench,
  WorkbenchActions actions, {
  required bool wide,
  required bool auxAllowed,
}) {
  final s = AppStrings.current;
  final task = workbench.activeTask;
  final controller = task?.controller;
  final diff = workbench.activeDiff;
  final agent = workbench.sidebarAgent;
  final layout = workbench.layout;
  final tabs = workbench.tabs;

  String toggle(bool open, String show, String hide) => s.t(open ? hide : show);

  return [
    if (agent != null)
      WorkbenchCommand(
        'new-task',
        s.t('sidebar.newTask'),
        WorkbenchCommandGroup.task,
        shortcut: commandKey(LogicalKeyboardKey.keyT),
        run: () => unawaited(actions.newTask(agent)),
      ),
    if (diff != null)
      WorkbenchCommand(
        'close-tab',
        s.t('workbench.cmdCloseDiff'),
        WorkbenchCommandGroup.task,
        shortcut: commandKey(LogicalKeyboardKey.keyW),
        run: () => workbench.closeDiff(diff.id),
      )
    else if (task != null)
      WorkbenchCommand(
        'close-tab',
        s.t('workbench.cmdCloseTask'),
        WorkbenchCommandGroup.task,
        shortcut: commandKey(LogicalKeyboardKey.keyW),
        run: () => unawaited(actions.closeTask(task)),
      ),
    if (task != null && controller!.busy)
      WorkbenchCommand(
        'stop',
        s.t('workbench.cmdStop'),
        WorkbenchCommandGroup.task,
        run: () => unawaited(controller.stop()),
      ),
    if (task != null && controller!.error != null) ...[
      WorkbenchCommand(
        'retry',
        s.t('workbench.cmdRetry'),
        WorkbenchCommandGroup.task,
        run: () => unawaited(actions.retry(task)),
      ),
      if (controller.authRejected)
        WorkbenchCommand(
          'update-token',
          s.t('acp.updateToken'),
          WorkbenchCommandGroup.task,
          run: () => unawaited(actions.updateToken(task)),
        ),
    ],
    if (tabs.length > 1) ...[
      WorkbenchCommand(
        'next-tab',
        s.t('workbench.cmdNextTab'),
        WorkbenchCommandGroup.task,
        shortcut: tabKey(forward: true),
        run: () => workbench.activateTab(_neighbour(workbench, 1)),
      ),
      WorkbenchCommand(
        'previous-tab',
        s.t('workbench.cmdPreviousTab'),
        WorkbenchCommandGroup.task,
        shortcut: tabKey(forward: false),
        run: () => workbench.activateTab(_neighbour(workbench, -1)),
      ),
    ],
    WorkbenchCommand(
      'home',
      s.t('sidebar.backHome'),
      WorkbenchCommandGroup.task,
      run: actions.goHome,
    ),
    if (wide) ...[
      WorkbenchCommand(
        'toggle-sidebar',
        toggle(layout.sidebarOpen, 'sidebar.expand', 'sidebar.collapse'),
        WorkbenchCommandGroup.view,
        shortcut: commandKey(LogicalKeyboardKey.keyB),
        run: () => workbench.setLayout(
          (current) => current.copyWith(sidebarOpen: !current.sidebarOpen),
        ),
      ),
      WorkbenchCommand(
        'toggle-bottom',
        toggle(
          layout.bottomOpen,
          'workbench.showBottom',
          'workbench.hideBottom',
        ),
        WorkbenchCommandGroup.view,
        shortcut: commandKey(LogicalKeyboardKey.keyJ),
        run: () => workbench.setLayout(
          (current) => current.copyWith(bottomOpen: !current.bottomOpen),
        ),
      ),
      if (auxAllowed) ...[
        WorkbenchCommand(
          'toggle-aux',
          toggle(layout.auxOpen, 'workbench.showAux', 'workbench.hideAux'),
          WorkbenchCommandGroup.view,
          shortcut: commandKey(LogicalKeyboardKey.backslash),
          run: () => workbench.setLayout(
            (current) => current.copyWith(auxOpen: !current.auxOpen),
          ),
        ),
        for (final (pane, key) in const [
          ('plan', 'workspace.plan'),
          ('usage', 'usage.title'),
          ('subagents', 'subagent.list'),
        ])
          WorkbenchCommand(
            'aux:$pane',
            s.t(key),
            WorkbenchCommandGroup.view,
            run: () => workbench.setLayout(
              (current) => current.copyWith(auxOpen: true, auxPane: pane),
            ),
          ),
      ],
      for (final (pane, key) in const [
        ('output', 'workbench.output'),
        ('changes', 'workspace.changes'),
        ('subagents', 'subagent.list'),
      ])
        WorkbenchCommand(
          'bottom:$pane',
          s.t(key),
          WorkbenchCommandGroup.view,
          run: () => workbench.setLayout(
            (current) => current.copyWith(bottomOpen: true, bottomPane: pane),
          ),
        ),
    ],
    for (final (index, tab) in tabs.indexed)
      WorkbenchCommand(
        'tab:${tab.id}',
        switch (tab) {
          TaskEntry() => tab.title,
          DiffTab() => tab.file.path.split('/').last,
        },
        WorkbenchCommandGroup.go,
        detail: switch (tab) {
          TaskEntry() => tab.controller.app.name,
          DiffTab() => tab.file.path,
        },
        // The first nine are a key away.
        shortcut: index < _digits.length ? commandKey(_digits[index]) : null,
        run: () => workbench.activateTab(tab),
      ),
  ];
}

/// The tab [steps] places from the one in front, around the end.
WorkbenchTab _neighbour(WorkbenchController workbench, int steps) {
  final tabs = workbench.tabs;
  final active = workbench.activeTab;
  final at = active == null ? 0 : tabs.indexOf(active);
  return tabs[(at + steps + tabs.length) % tabs.length];
}
