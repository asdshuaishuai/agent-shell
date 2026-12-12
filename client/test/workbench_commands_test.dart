import 'dart:async';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/workbench/chrome/commands.dart';
import 'package:agent_shell_mvp/workbench/chrome/menu_bar.dart';
import 'package:agent_shell_mvp/workbench/task_registry.dart';
import 'package:agent_shell_mvp/workbench/workbench_actions.dart';
import 'package:agent_shell_mvp/workbench/workbench_controller.dart';
import 'package:agent_shell_mvp/workbench/workspace_change.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// Lets the events already sent reach a controller.
Future<void> delivered() => Future<void>.delayed(Duration.zero);

/// Waits until [condition] holds, for sessions that connect on their own.
Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await delivered();
  }
  expect(condition(), isTrue, reason: 'the condition was not reached in time');
}

/// The page's part, doing nothing: the commands are what is under test.
WorkbenchActions quiet() => WorkbenchActions(
  newTask: (_) async {},
  pickWorkspace: (_) async {},
  select: (_, _) async {},
  openTask: (_) {},
  closeTask: (_) async {},
  retry: (_) async {},
  updateToken: (_) async {},
  showSubagent: (_, _) {},
  showAllSubagents: (_) {},
  showUsage: () {},
  showPalette: () {},
  showWaiting: () {},
  goHome: () {},
);

/// One list feeds the keys, the palette and the menu bar: what the workbench
/// offers depends on what is open and on which layout is drawn.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final step = stepApp();
  late WorkbenchController workbench;

  /// A desk; `useSideBySide` and the plan bar's tests say what fits in it.
  const desk = Size(1440, 900);

  setUp(() {
    prepareWorkbenchTest();
    workbench = WorkbenchController(
      agents: [step],
      registry: TaskRegistry(
        sessionFactory: (app, target) async => FakeAgentSession(),
      ),
    );
  });

  tearDown(() async {
    await workbench.close();
    workbench.dispose();
    endWorkbenchTest();
    debugDefaultTargetPlatformOverride = null;
  });

  Future<TaskEntry> open() async {
    final entry = await workbench.registry.open(step);
    await until(() => entry.controller.session != null);
    return entry;
  }

  /// What a window [size] offers; a desk by default.
  List<WorkbenchCommand> commands({Size size = desk}) =>
      workbenchCommands(workbench, quiet(), size: size);

  List<String> ids({Size size = desk}) => [
    for (final command in commands(size: size)) command.id,
  ];

  WorkbenchCommand byId(String id, {Size size = desk}) =>
      commands(size: size).firstWhere((command) => command.id == id);

  test('a desk is asked how it is laid out, a phone is not', () async {
    expect(ids(), [
      'new-task',
      'home',
      'toggle-sidebar',
      'files',
      'toggle-bottom',
      'toggle-aux',
      'aux:plan',
      'aux:usage',
      'aux:subagents',
      'bottom:output',
      'bottom:changes',
      'bottom:subagents',
      // Said, and greyed, until there is a second tab to show.
      'toggle-split',
    ]);

    final entry = await open();
    expect(
      ids(),
      containsAll(['close-tab', 'tab:${entry.id}']),
      reason: 'the task in front can be closed and returned to',
    );

    expect(ids(size: const Size(390, 844)), [
      'new-task',
      'close-tab',
      'home',
      'tab:${entry.id}',
    ]);
    // Too narrow for the side panel: nothing offers to show it. Two side by
    // side need a wider window still.
    const narrow = Size(1100, 760);
    expect(ids(size: narrow), isNot(contains('toggle-aux')));
    expect(ids(size: narrow), isNot(contains('aux:plan')));
    expect(ids(size: narrow), isNot(contains('toggle-split')));
    expect(
      ids(size: const Size(1300, 800)),
      allOf(contains('toggle-aux'), isNot(contains('toggle-split'))),
    );
  });

  test(
    'a file in front is closed as a tab, and the files can be asked for',
    () async {
      final entry = await open();
      workbench.openFile(entry, 'lib/main.dart');
      expect(ids(), containsAll(['close-tab', 'tab:file-1']));
      final onFile = byId('close-tab');
      expect(onFile.label, AppStrings.current.t('workbench.cmdCloseTab'));
      onFile.run!();
      expect(ids(), isNot(contains('tab:file-1')));

      // A way back to a file, with where it is.
      workbench.openFile(entry, 'lib/main.dart');
      final back = commands().firstWhere(
        (command) => command.id.startsWith('tab:file-'),
      );
      expect(back.detail, 'lib/main.dart');

      expect(byId('files').label, 'Show the files of the workspace');
      expect(shortcutLabel(byId('files').shortcut!), 'Ctrl+Shift+E');
      workbench.setLayout((layout) => layout.copyWith(sidebarOpen: false));
      byId('files').run!();
      expect(workbench.filesInSidebar, isTrue);
      expect(workbench.layout.sidebarOpen, isTrue);
      // Asking for an agent's tasks shows those again; a task put in front
      // alone leaves the files where they are.
      workbench.showInSidebar(step);
      expect(workbench.filesInSidebar, isTrue);
      workbench.showTasksInSidebar(step);
      expect(workbench.filesInSidebar, isFalse);
    },
  );

  test('the two subagent panes say where they open', () {
    final s = AppStrings.current;
    // The same name and the same list; only the place tells them apart.
    expect(byId('aux:subagents').label, byId('bottom:subagents').label);
    expect(byId('aux:subagents').detail, s.t('workbench.inAux'));
    expect(byId('bottom:subagents').detail, s.t('workbench.inBottom'));
    expect(byId('aux:plan').detail, isNull);
    expect(byId('bottom:output').detail, isNull);
  });

  test('a second tab can be shown beside the one in front', () async {
    final first = await open();
    await open();
    final split = byId('toggle-split');
    expect(split.label, 'Show beside');
    // The task used before the one in front is what would go beside it.
    expect(split.detail, first.title, reason: 'the palette names it');
    expect(shortcutLabel(split.shortcut!), 'Ctrl+Alt+\\');
    expect(byId('toggle-split').run, isNotNull);

    byId('toggle-split').run!();
    expect(workbench.splitTab, same(first));
    expect(workbench.splitShown(desk), isTrue);
    expect(byId('toggle-split').label, 'Stop showing beside');
    expect(byId('toggle-split').detail, isNull);

    // Beside two conversations the plan bar gives way in this width.
    expect(ids(), isNot(contains('toggle-aux')));
    expect(
      ids(size: const Size(1540, 900)),
      allOf(contains('toggle-aux'), contains('aux:plan')),
    );

    byId('toggle-split').run!();
    expect(workbench.splitShown(desk), isFalse);
    expect(byId('toggle-split').label, 'Show beside');

    // Narrower than two, there is nothing to ask.
    await open();
    expect(ids(size: const Size(1300, 800)), isNot(contains('toggle-split')));
  });

  test('a running task can be stopped, a failed one tried again', () async {
    final entry = await open();
    expect(ids(), isNot(contains('stop')));
    expect(ids(), isNot(contains('retry')));

    unawaited(entry.controller.send('a turn'));
    expect(ids(), contains('stop'));

    entry.controller.failConnecting(Exception('connection refused'));
    expect(ids(), allOf(contains('stop'), contains('retry')));
    expect(ids(), isNot(contains('update-token')));

    entry.controller.failConnecting(Exception('HTTP 401 Unauthorized'));
    expect(ids(), contains('update-token'));
  });

  test('the keys around the tabs go round them, changes included', () async {
    final first = await open();
    final second = await open();
    workbench.openDiff(
      first,
      WorkspaceFileChange(path: 'lib/a.dart', oldText: '', newText: 'a'),
    );
    expect(
      [for (final tab in workbench.tabs) tab.id],
      [first.id, 'diff-1', second.id],
    );

    // A change is closed without a word, a task by the page, which asks.
    workbench.activateTab(workbench.diffTabs.first);
    final onDiff = commands().firstWhere((c) => c.id == 'close-tab');
    expect(onDiff.label, AppStrings.current.t('workbench.cmdCloseTab'));
    expect(shortcutLabel(onDiff.shortcut!), 'Ctrl+W');
    onDiff.run!();
    expect(workbench.diffTabs, isEmpty);

    workbench.activateTask(second);
    final onTask = commands().firstWhere((c) => c.id == 'close-tab');
    expect(onTask.label, AppStrings.current.t('workbench.cmdCloseTask'));

    // Closing the change leaves two tabs; the way around them follows them.
    workbench.activateTask(first);
    WorkbenchCommand byId(String id) =>
        commands().firstWhere((c) => c.id == id);
    byId('next-tab').run!();
    expect(workbench.activeTask, same(second));
    byId('next-tab').run!();
    expect(workbench.activeTask, same(first), reason: 'round the end');
    byId('previous-tab').run!();
    expect(workbench.activeTask, same(second));
    byId('tab:${first.id}').run!();
    expect(workbench.activeTask, same(first));
  });

  test('the first nine tabs are a key away, by their order', () async {
    for (var i = 0; i < 4; i++) {
      await open();
    }
    final go = commands().where((c) => c.group == WorkbenchCommandGroup.go);
    expect(go.length, 4);
    expect(go.map((c) => shortcutLabel(c.shortcut!)), [
      'Ctrl+1',
      'Ctrl+2',
      'Ctrl+3',
      'Ctrl+4',
    ]);
    // What tells one from another is the agent, or the file.
    expect(go.first.detail, 'StepCode');
  });

  test('a key is written as it is on that system', () {
    expect(shortcutLabel(commandKey(LogicalKeyboardKey.keyK)), 'Ctrl+K');
    expect(
      shortcutLabel(commandKey(LogicalKeyboardKey.keyK, shift: true)),
      'Ctrl+Shift+K',
    );

    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    expect(shortcutLabel(commandKey(LogicalKeyboardKey.keyK)), '⌘K');
    expect(
      shortcutLabel(commandKey(LogicalKeyboardKey.keyK, shift: true)),
      '⇧⌘K',
    );
    expect(shortcutLabel(tabKey(forward: true)), '⌥⌘→');
  });

  test(
    'the menu bar offers what the palette does, under the same names',
    () async {
      final entry = await open();
      final list = commands();
      final menus = menuBarMenus(
        list,
        AppStrings.current,
        onPalette: () {},
        onEdit: (_) {},
      );

      // The system's own menus are only added where the system has them.
      expect(menus.map((menu) => menu.label), [
        'File',
        'View',
        'Task',
        'Go to',
      ]);

      final view = menus[1].menus;
      expect(view.first.label, 'Command palette');
      expect(shortcutLabel(view.first.shortcut! as SingleActivator), 'Ctrl+K');
      // The switches sit between lines of their own; the files and the
      // panels follow.
      final switches = view.whereType<PlatformMenuItemGroup>().single.members;
      // Each is named for what it would do from the arrangement as left.
      expect(switches.map((item) => item.label), [
        'Collapse sidebar',
        'Show output and changes',
        'Hide plan and details',
        'Show beside',
      ]);
      expect(
        [
          for (final item in view.skip(1))
            if (item is! PlatformMenuItemGroup) item.label,
        ],
        [
          'Show the files of the workspace',
          'Plan',
          'Usage',
          'Subagents',
          'Output',
          'Changes',
        ],
      );

      // One tab: getting around the tabs is said, and greyed.
      final task = menus[2].menus;
      final next = task.lastWhere((item) => item.label == 'Next tab');
      expect(next.onSelected, isNull);
      expect(
        menus[3].menus.single.label,
        entry.title,
        reason: 'the way to the task in front is named as its tab is',
      );

      // On a Mac the system's own menus close ranks around the workbench's.
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final asked = <Intent>[];
      final onMac = menuBarMenus(
        list,
        AppStrings.current,
        onPalette: () {},
        onEdit: asked.add,
      );
      expect(onMac.map((menu) => menu.label), [
        'Agent Shell',
        'File',
        'Edit',
        'View',
        'Task',
        'Go to',
        'Window',
      ]);

      // The system adds no Edit menu: left out, its keys would have nowhere
      // to be read. Each item does what its key does, to what has the focus.
      // What moves text sits in a group of its own, set off by lines.
      final menu = onMac[2].menus;
      final group = menu.whereType<PlatformMenuItemGroup>().single.members;
      final edit = [...menu.take(2), ...group, menu.last];
      expect(edit.map((item) => item.label), [
        'Undo',
        'Redo',
        'Cut',
        'Copy',
        'Paste',
        'Select All',
      ]);
      expect(
        edit.map((item) => shortcutLabel(item.shortcut! as SingleActivator)),
        ['⌘Z', '⇧⌘Z', '⌘X', '⌘C', '⌘V', '⌘A'],
      );
      for (final item in edit) {
        item.onSelected!();
      }
      expect(asked.map((intent) => intent.runtimeType), [
        UndoTextIntent,
        RedoTextIntent,
        CopySelectionTextIntent,
        CopySelectionTextIntent,
        PasteTextIntent,
        SelectAllTextIntent,
      ]);
      // To cut is to copy and take the text away.
      expect((asked[2] as CopySelectionTextIntent).collapseSelection, isTrue);
      expect(asked[3], same(CopySelectionTextIntent.copy));
    },
  );

  test('every command reachable by a key has a key of its own', () async {
    await open();
    final keys = [
      for (final command in commands())
        if (command.shortcut != null) command.shortcut!,
    ];
    expect(
      keys.toSet().length,
      keys.length,
      reason: 'no two share a key, modifiers included',
    );
  });
}
