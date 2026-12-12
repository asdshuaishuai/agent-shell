import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import 'commands.dart';

/// The workbench in the menu bar of a Mac: the app's own menu, then File,
/// Edit, View, Task, the tabs under Go to, and Window.
///
/// The items are the commands the palette lists too, each with the key that
/// runs it. What the system keeps to itself, the Apple menu and the list of
/// windows, is not asked for and not in the way. Where the desktop has no
/// menu bar this is only the [child].
class WorkbenchMenuBar extends StatelessWidget {
  const WorkbenchMenuBar({
    super.key,
    required this.commands,
    required this.onPalette,
    required this.child,
  });

  final List<WorkbenchCommand> commands;
  final VoidCallback onPalette;
  final Widget child;

  /// The palette's own key, as the View menu shows it.
  static SingleActivator get paletteKey => commandKey(LogicalKeyboardKey.keyK);

  @override
  Widget build(BuildContext context) => PlatformMenuBar(
    menus: menuBarMenus(
      commands,
      AppStrings.current,
      onPalette: onPalette,
      onEdit: _askTheFocus,
    ),
    child: child,
  );

  /// Does to what has the focus what an Edit item says, the way the key for
  /// it would have. (A key that the workbench already answered never reaches
  /// the menu, so nothing is done twice.)
  static void _askTheFocus(Intent intent) {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context != null) Actions.maybeInvoke(context, intent);
  }
}

/// The menus of the workbench. A group of items is set off by a line before
/// and after it, so a group is only ever placed between other items.
///
/// The system's own items, About or Minimize, and the Edit menu are only
/// there where the system has a menu bar: on a Mac.
List<PlatformMenu> menuBarMenus(
  List<WorkbenchCommand> commands,
  AppStrings strings, {
  required VoidCallback onPalette,
  required void Function(Intent intent) onEdit,
}) {
  final s = strings;
  final mac = defaultTargetPlatform == TargetPlatform.macOS;
  final of = <String, WorkbenchCommand>{
    for (final command in commands) command.id: command,
  };

  PlatformMenuItem item(WorkbenchCommand command) => PlatformMenuItem(
    label: command.label,
    shortcut: command.shortcut,
    onSelected: command.run,
  );

  /// The commands of these ids that there are, in this order.
  List<PlatformMenuItem> items(List<String> ids) => [
    for (final id in ids)
      if (of[id] case final command?) item(command),
  ];

  /// An item of the Edit menu: named as the system names it, under the key
  /// the system gives it.
  PlatformMenuItem edit(
    String label,
    LogicalKeyboardKey key,
    Intent intent, {
    bool shift = false,
  }) => PlatformMenuItem(
    label: s.t(label),
    shortcut: commandKey(key, shift: shift),
    onSelected: () => onEdit(intent),
  );

  final toggles = items([
    'toggle-sidebar',
    'toggle-bottom',
    'toggle-aux',
    'toggle-split',
  ]);
  final tabs = [
    for (final command in commands)
      if (command.group == WorkbenchCommandGroup.go) item(command),
  ];

  return [
    // First, as the system expects: its title gives way to the app's name.
    if (mac)
      const PlatformMenu(
        label: 'Agent Shell',
        menus: [
          PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.about),
          PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.servicesSubmenu,
          ),
          PlatformMenuItemGroup(
            members: [
              PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.hide),
              PlatformProvidedMenuItem(
                type: PlatformProvidedMenuItemType.hideOtherApplications,
              ),
              PlatformProvidedMenuItem(
                type: PlatformProvidedMenuItemType.showAllApplications,
              ),
            ],
          ),
          PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.quit),
        ],
      ),
    PlatformMenu(
      label: s.t('workbench.menuFile'),
      menus: items(['new-task', 'close-tab', 'home']),
    ),
    // Undo, then what moves text, then what picks it out. The system adds
    // no menu of its own: left out, there is nowhere to read these keys.
    if (mac)
      PlatformMenu(
        label: s.t('workbench.menuEdit'),
        menus: [
          edit(
            'workbench.cmdUndo',
            LogicalKeyboardKey.keyZ,
            const UndoTextIntent(SelectionChangedCause.keyboard),
          ),
          edit(
            'workbench.cmdRedo',
            LogicalKeyboardKey.keyZ,
            const RedoTextIntent(SelectionChangedCause.keyboard),
            shift: true,
          ),
          PlatformMenuItemGroup(
            members: [
              edit(
                'workbench.cmdCut',
                LogicalKeyboardKey.keyX,
                const CopySelectionTextIntent.cut(
                  SelectionChangedCause.toolbar,
                ),
              ),
              edit(
                'workbench.cmdCopy',
                LogicalKeyboardKey.keyC,
                CopySelectionTextIntent.copy,
              ),
              edit(
                'workbench.cmdPaste',
                LogicalKeyboardKey.keyV,
                const PasteTextIntent(SelectionChangedCause.toolbar),
              ),
            ],
          ),
          edit(
            'workbench.cmdSelectAll',
            LogicalKeyboardKey.keyA,
            const SelectAllTextIntent(SelectionChangedCause.toolbar),
          ),
        ],
      ),
    PlatformMenu(
      label: s.t('workbench.menuView'),
      menus: [
        PlatformMenuItem(
          label: s.t('workbench.palette'),
          shortcut: WorkbenchMenuBar.paletteKey,
          onSelected: onPalette,
        ),
        // The panels follow the switches, so the lines around those have
        // an item on their right too.
        if (toggles.isNotEmpty) PlatformMenuItemGroup(members: toggles),
        ...items([
          'files',
          'aux:plan',
          'aux:usage',
          'aux:subagents',
          'bottom:output',
          'bottom:changes',
        ]),
      ],
    ),
    PlatformMenu(
      label: s.t('workbench.menuTask'),
      menus: [
        ...items(['stop', 'task-settings', 'retry', 'update-token']),
        // Getting around the tabs is always there, greyed with a single tab.
        for (final forward in [true, false])
          if (of[forward ? 'next-tab' : 'previous-tab'] case final command?)
            item(command)
          else
            PlatformMenuItem(
              label: s.t(
                forward ? 'workbench.cmdNextTab' : 'workbench.cmdPreviousTab',
              ),
              shortcut: tabKey(forward: forward),
            ),
      ],
    ),
    if (tabs.isNotEmpty)
      PlatformMenu(label: s.t('workbench.menuGo'), menus: tabs),
    // Named as the system names it, for the items it adds of its own.
    if (mac)
      const PlatformMenu(
        label: 'Window',
        menus: [
          PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.minimizeWindow,
          ),
          PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.zoomWindow,
          ),
          PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.arrangeWindowsInFront,
          ),
        ],
      ),
  ];
}
