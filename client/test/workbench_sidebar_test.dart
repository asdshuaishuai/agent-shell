import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/workbench/chrome/sidebar.dart';
import 'package:agent_shell_mvp/workbench/layout_store.dart';
import 'package:agent_shell_mvp/workbench/task_registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';

import 'package:agent_shell_mvp/workbench/task_controller.dart';

import 'support/workbench_harness.dart';

/// The sidebar of the wide workbench: the tasks that are open, then the
/// workspaces and tasks the agent remembers.
void main() {
  setUp(prepareWorkbenchTest);
  tearDown(endWorkbenchTest);

  final catalog = AgentWorkspaceIndex(
    workspaces: [
      const AgentWorkspaceInfo(
        cwd: '/Users/test/projects/agent_shell_mvp',
        name: 'agent_shell_mvp',
        sessionCount: 2,
        sessions: [
          AgentTaskInfo(id: 'session-1', name: 'Fix the workspace pane'),
          AgentTaskInfo(
            id: 'session-2',
            name: 'A very long task title that should wrap or ellipsize',
          ),
        ],
      ),
      const AgentWorkspaceInfo(
        cwd: '/Users/test/projects/deepcodeUI',
        name: 'deepcodeUI',
        sessionCount: 1,
        sessions: [AgentTaskInfo(id: 'session-3', name: 'Design the app')],
      ),
    ],
  );

  final longCatalog = AgentWorkspaceIndex(
    workspaces: [
      AgentWorkspaceInfo(
        cwd: '/Users/test/projects/long_history',
        name: 'long_history',
        sessionCount: 15,
        sessions: [
          for (var i = 1; i <= 15; i++)
            AgentTaskInfo(id: 'long-$i', name: 'Task $i'),
        ],
      ),
    ],
  );

  /// An open task whose title is [title], closed when the test ends.
  Future<TaskEntry> task(String id, String title) async {
    final controller = TaskController(
      app: stepApp(),
      sessionFactory: (app, target) async => FakeAgentSession(),
    );
    addTearDown(controller.close);
    await controller.connect(
      selection: WorkspaceSelection(cwd: '/w/$id', workspaceName: title),
    );
    return TaskEntry(
      id: id,
      controller: controller,
      agentId: 'step',
      lastUsed: DateTime(2026),
    );
  }

  Widget build({
    List<TaskEntry> open = const [],
    String? activeTaskId,
    AgentWorkspaceIndex? catalog,
    String? selectedTask,
    bool loading = false,
    bool canPick = true,
    double width = WorkbenchLayout.defaultSidebarWidth,
    double scale = 1,
    void Function(AgentWorkspaceInfo workspace, AgentTaskInfo task)? onTask,
  }) => MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 720),
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: SizedBox(
          width: width,
          height: 720,
          child: WorkbenchSidebar(
            agent: stepApp(),
            openTasks: open,
            activeTaskId: activeTaskId,
            selection: WorkspaceSelection(
              cwd: '/Users/test/projects/agent_shell_mvp',
              workspaceName: 'agent_shell_mvp',
              sessionId: selectedTask ?? 'session-1',
            ),
            index: catalog,
            loading: loading,
            onNewTask: () {},
            onOpenTask: (_) {},
            onSelectWorkspace: (_) {},
            onSelectTask: onTask ?? (workspace, task) {},
            onPickWorkspace: canPick ? () {} : null,
          ),
        ),
      ),
    ),
  );

  testWidgets('lists the open tasks, then what the agent remembers', (
    tester,
  ) async {
    AgentTaskInfo? picked;
    final first = await task('t1', 'Fix the login flow');
    final second = await task('t2', 'Write the release notes');
    await tester.pumpWidget(
      build(
        open: [first, second],
        activeTaskId: 't2',
        catalog: catalog,
        onTask: (workspace, info) => picked = info,
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('OPEN TASKS'), findsOneWidget);
    expect(find.text('Fix the login flow'), findsOneWidget);
    expect(find.text('Write the release notes'), findsOneWidget);
    expect(find.text('StepCode'), findsOneWidget);
    expect(find.text('New task'), findsOneWidget);
    // A workspace is named once, by the group of its tasks; the way to
    // another one is a button in the caption.
    expect(find.text('agent_shell_mvp'), findsOneWidget);
    expect(find.byTooltip('Choose a workspace'), findsOneWidget);
    expect(find.text('Fix the workspace pane'), findsOneWidget);

    await tester.tap(find.text('Fix the workspace pane'));
    expect(picked?.id, 'session-1');
  });

  testWidgets('a long task list folds behind "Show all"', (tester) async {
    await tester.pumpWidget(build(catalog: longCatalog));
    await tester.pumpAndSettle();

    expect(find.text('Task 12'), findsOneWidget);
    expect(find.text('Task 13'), findsNothing);
    expect(find.text('Show all (15)'), findsOneWidget);

    await tester.ensureVisible(find.text('Show all (15)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show all (15)'));
    await tester.pumpAndSettle();
    expect(find.text('Task 13'), findsOneWidget);
    expect(find.text('Task 15'), findsOneWidget);
    expect(find.text('Show all (15)'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the task in use is never one of the folded tasks', (
    tester,
  ) async {
    await tester.pumpWidget(
      build(catalog: longCatalog, selectedTask: 'long-15'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Task 15'), findsOneWidget);
    expect(find.text('Show all (15)'), findsNothing);
  });

  testWidgets('it says so while the agent is asked', (tester) async {
    await tester.pumpWidget(build(loading: true));
    // The spinner of the row never settles, and is not meant to.
    await tester.pump();
    expect(find.text('Reading workspaces…'), findsOneWidget);
  });

  testWidgets('an agent without workspaces offers no picker', (tester) async {
    await tester.pumpWidget(build(canPick: false));
    await tester.pumpAndSettle();
    expect(find.text('Choose a workspace'), findsNothing);
    expect(find.text('No tasks yet'), findsNothing);
  });

  testWidgets('it survives 2x text at its narrowest', (tester) async {
    final long = await task('t1', 'A long open task title that has to wrap');
    await tester.pumpWidget(
      build(
        open: [long],
        activeTaskId: 't1',
        catalog: catalog,
        width: WorkbenchLayout.sidebarMin,
        scale: 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
