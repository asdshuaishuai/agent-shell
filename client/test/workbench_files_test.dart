import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/workspace_files.dart';
import 'package:agent_shell_mvp/ui/app_widgets.dart';
import 'package:agent_shell_mvp/workbench/chrome/tab_strip.dart';
import 'package:agent_shell_mvp/workbench/panes/files_pane.dart';
import 'package:agent_shell_mvp/workbench/views/file_change_view.dart';
import 'package:agent_shell_mvp/workbench/views/composer.dart';
import 'package:agent_shell_mvp/workbench/views/file_view.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ColoredBox;
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

const _project = '/w/project';

/// A tool call that changed one file.
AcpToolCall _editOf(String path) => AcpToolCall(
  toolCallId: 'edit-$path',
  title: 'Edit $path',
  status: 'completed',
  kind: 'edit',
  diffs: [AcpDiff(path: path, oldText: 'before', newText: 'after')],
);

WorkspaceFileEntry _dir(String name) =>
    WorkspaceFileEntry(name: name, kind: WorkspaceFileKind.dir);

WorkspaceFileEntry _file(String name, int size) =>
    WorkspaceFileEntry(name: name, kind: WorkspaceFileKind.file, size: size);

/// The files of the workspace at hand: a tree in the sidebar of a desk that
/// opens files in tabs, and a tab of the panel on a phone that shows a file
/// over the screen.
void main() {
  setUp(prepareWorkbenchTest);

  const desk = Size(1440, 900);
  const phone = Size(390, 844);

  /// What the bridge would say of each folder, by path.
  late Map<String, List<WorkspaceFileEntry>> folders;

  /// What it would say of each file's text, by path.
  late Map<String, String> texts;

  /// Every request, as it was made.
  late List<String> asked;

  /// One stand-in session per task.
  late List<FakeAgentSession> sessions;

  setUp(() {
    folders = {
      '': [_dir('lib'), _dir('test'), _file('README.md', 12)],
      'lib': [_dir('shell'), _file('main.dart', 28)],
      'lib/shell': [_file('panel.dart', 40)],
      'test': <WorkspaceFileEntry>[],
    };
    texts = {
      'README.md': '# Project\n\nOne line.\n',
      'lib/main.dart': "void main() {\n  print('hi');\n}\n",
      'lib/shell/panel.dart': 'class Panel {}\n',
    };
    asked = [];
    sessions = [];
    WorkspaceFilesClient.debugList =
        (target, {required agent, required cwd, required path}) async {
          asked.add('list:$path');
          final entries = folders[path];
          if (entries == null) {
            throw const WorkspaceFilesException(WorkspaceFilesProblem.notFound);
          }
          return entries;
        };
    WorkspaceFilesClient.debugRead =
        (target, {required agent, required cwd, required path}) async {
          asked.add('read:$path');
          final text = texts[path];
          if (text == null) {
            throw const WorkspaceFilesException(WorkspaceFilesProblem.notFound);
          }
          return WorkspaceFileText(
            path: path,
            size: text.length,
            content: text,
          );
        };
    WorkbenchPage.debugSessionFactory = (app, target) async {
      final session = FakeAgentSession();
      sessions.add(session);
      return session;
    };
    // One task, at work in a workspace the bridge lists.
    WorkbenchPage.debugSeed = (workbench) => workbench.registry.open(
      stepApp(),
      selection: const WorkspaceSelection(
        cwd: _project,
        workspaceName: 'project',
      ),
      target: 'ws://127.0.0.1:8799/step?cwd=%2Fw%2Fproject',
    );
  });

  tearDown(() {
    WorkspaceFilesClient.debugList = null;
    WorkspaceFilesClient.debugRead = null;
    WorkbenchPage.debugSeed = null;
    endWorkbenchTest();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
    // The keys before the last are held, the last is tapped.
    for (final key in keys.take(keys.length - 1)) {
      await tester.sendKeyDownEvent(key);
    }
    await tester.sendKeyEvent(keys.last);
    for (final key in keys.take(keys.length - 1).toList().reversed) {
      await tester.sendKeyUpEvent(key);
    }
    await settle(tester);
  }

  Finder fileView() => find.byType(FileView);

  Finder fileTab(String name) => find.descendant(
    of: find.byType(WorkbenchTabStrip),
    matching: find.text(name),
  );

  Finder inTree(String text) =>
      find.descendant(of: find.byType(FilesPane), matching: find.text(text));

  /// Asks for a file to go beside what is in front, with the option key.
  Future<void> optionClick(WidgetTester tester, Finder finder) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.tap(finder, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(tester);
  }

  testWidgets('the files of the workspace at hand are a tree in the sidebar', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: desk);
    await settle(tester);
    expect(
      find.text('New task'),
      findsOneWidget,
      reason: 'the tasks are shown',
    );
    expect(find.byType(FilesPane), findsNothing);

    await tester.tap(find.byTooltip('Files'));
    await settle(tester);

    expect(find.text('New task'), findsNothing, reason: 'the files took over');
    expect(find.text('lib'), findsOneWidget);
    expect(find.text('test'), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
    expect(asked, ['list:'], reason: 'only the workspace folder was asked for');

    // A folder opens where it stands, and is read when it first does.
    await tester.tap(inTree('lib'));
    await settle(tester);
    expect(find.text('main.dart'), findsOneWidget);
    expect(find.text('shell'), findsOneWidget);
    expect(asked, ['list:', 'list:lib']);
    await tester.tap(inTree('lib'));
    await settle(tester);
    expect(find.text('main.dart'), findsNothing, reason: 'and closes there');

    // An empty folder says so.
    await tester.tap(inTree('test'));
    await settle(tester);
    expect(
      find.text(AppStrings.current.t('workbench.filesEmpty')),
      findsOneWidget,
    );
  });

  testWidgets('a file is shown in a tab of its own, numbered by line', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: desk);
    await settle(tester);
    await tester.tap(find.byTooltip('Files'));
    await settle(tester);
    await tester.tap(inTree('lib'));
    await settle(tester);

    await tester.tap(inTree('main.dart'));
    await settle(tester);

    expect(fileView(), findsOneWidget);
    expect(fileTab('main.dart'), findsOneWidget);
    expect(find.text("void main() {"), findsOneWidget);
    expect(find.text("  print('hi');"), findsOneWidget);
    expect(
      find.descendant(of: fileView(), matching: find.text('3')),
      findsOneWidget,
      reason: 'the lines are numbered',
    );
    expect(asked, contains('read:lib/main.dart'));

    // Picking it again is the same tab; the key that closes a tab closes it.
    await tester.tap(inTree('main.dart'));
    await settle(tester);
    expect(fileView(), findsOneWidget);
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.keyW,
    ]);
    expect(fileView(), findsNothing);
    expect(fileTab('main.dart'), findsNothing);
    expect(find.byType(FilesPane), findsOneWidget, reason: 'the tree stays');
  });

  testWidgets(
    'a file asked for with the option key goes beside the task in front',
    (tester) async {
      await openWorkbench(tester, app: stepApp(), size: desk);
      await settle(tester);
      await tester.tap(find.byTooltip('Files'));
      await settle(tester);

      await optionClick(tester, inTree('README.md'));

      expect(fileView(), findsOneWidget);
      expect(
        find.byTooltip('Swap the two panes'),
        findsOneWidget,
        reason: 'under the strip of the pane beside',
      );
      expect(find.text('One line.'), findsOneWidget);
      expect(fileTab('README.md'), findsOneWidget);

      // Refreshing the tree also invalidates cached file text, so the open
      // file reloads once. Refreshing from the file itself reads it again.
      var reads = asked.where((ask) => ask.startsWith('read:')).length;
      await tester.tap(
        find.byTooltip(AppStrings.current.t('workbench.filesRefresh')).first,
      );
      await settle(tester);
      expect(asked.where((ask) => ask.startsWith('list:')).length, 2);
      expect(asked.where((ask) => ask.startsWith('read:')).length, reads + 1);

      await tester.tap(
        find.descendant(
          of: fileView(),
          matching: find.byTooltip(
            AppStrings.current.t('workbench.filesRefresh'),
          ),
        ),
      );
      await settle(tester);
      reads = asked.where((ask) => ask.startsWith('read:')).length;
      expect(reads, 3);
    },
  );

  testWidgets('the files are asked for by their key, and let go for an agent', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: desk);
    await settle(tester);
    await press(tester, [
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.keyE,
    ]);
    expect(find.byType(FilesPane), findsOneWidget);

    // An agent of the bar brings its tasks back.
    await tester.tap(find.byTooltip('StepCode'));
    await settle(tester);
    expect(find.byType(FilesPane), findsNothing);
    expect(find.text('New task'), findsOneWidget);
  });

  testWidgets('a bridge that does not serve files says so, and asks again', (
    tester,
  ) async {
    WorkspaceFilesClient.debugList =
        (target, {required agent, required cwd, required path}) async =>
            throw const WorkspaceFilesException(
              WorkspaceFilesProblem.unavailable,
            );
    await openWorkbench(tester, app: stepApp(), size: desk);
    await settle(tester);
    await tester.tap(find.byTooltip('Files'));
    await settle(tester);

    expect(
      find.text(AppStrings.current.t('workbench.filesUnavailable')),
      findsOneWidget,
    );
    var askedAgain = 0;
    WorkspaceFilesClient.debugList =
        (target, {required agent, required cwd, required path}) async {
          askedAgain += 1;
          return folders[path] ?? [];
        };
    await tester.tap(find.text(AppStrings.current.t('common.retry')));
    await settle(tester);
    expect(askedAgain, 1);
    expect(find.text('lib'), findsOneWidget);
  });

  testWidgets(
    'a file the task changed is marked, and the mark opens the change',
    (tester) async {
      await openWorkbench(tester, app: stepApp(), size: desk);
      await settle(tester);
      sessions.single.emit(_editOf('lib/main.dart'));
      await settle(tester);
      await tester.tap(find.byTooltip('Files'));
      await settle(tester);
      await tester.tap(inTree('lib'));
      await settle(tester);

      final mark = find.descendant(
        of: find.byType(FilesPane),
        matching: find.text('M'),
      );
      expect(mark, findsOneWidget, reason: 'main.dart was changed');
      await tester.tap(mark);
      await settle(tester);
      expect(find.byType(FileDiffView), findsOneWidget);
      expect(find.text('main.dart'), findsWidgets);

      // From the file itself, its change is a step away.
      await press(tester, [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.digit1,
      ]);
      await settle(tester);
      await tester.tap(inTree('main.dart'));
      await settle(tester);
      expect(
        find.descendant(of: fileView(), matching: find.text('Modified')),
        findsOneWidget,
        reason: 'the strip above the file names how the task changed it',
      );
    },
  );

  testWidgets(
    'on a phone the files are a tab of the panel, and a file covers the screen',
    (tester) async {
      await openWorkbench(tester, app: stepApp(), size: phone);
      await settle(tester);
      expect(
        find.byTooltip('Files'),
        findsOneWidget,
        reason: 'a tab of the panel',
      );

      await tester.tap(find.byTooltip('Files'));
      await settle(tester);
      expect(find.byType(FilesPane), findsOneWidget);
      expect(find.text('lib'), findsOneWidget);
      expect(fileView(), findsNothing);

      await tester.tap(inTree('README.md'));
      await settle(tester);
      expect(fileView(), findsOneWidget);
      expect(find.text('One line.'), findsOneWidget);
      expect(
        find.descendant(
          of: fileView(),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is ColoredBox &&
                widget.color == editorColor(tester.element(fileView())),
          ),
        ),
        findsOneWidget,
        reason: 'the file has a ground of its own over the conversation',
      );
      expect(
        find.byType(TaskComposer),
        findsOneWidget,
        reason: 'the agent stays reachable',
      );

      await tester.tap(
        find.descendant(
          of: fileView(),
          matching: find.byTooltip(AppStrings.current.t('common.close')),
        ),
      );
      await settle(tester);
      expect(fileView(), findsNothing);
      expect(find.text('lib'), findsOneWidget, reason: 'back in the tree');
    },
  );
}
