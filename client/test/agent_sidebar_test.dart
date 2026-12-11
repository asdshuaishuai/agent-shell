import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/widgets/agent_sidebar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
  });

  final index = AgentWorkspaceIndex(
    workspaces: [
      AgentWorkspaceInfo(
        cwd: '/Users/test/projects/agent_shell_mvp',
        name: 'agent_shell_mvp',
        sessionCount: 2,
        sessions: const [
          AgentTaskInfo(id: 'session-1', name: 'Fix the workspace pane'),
          AgentTaskInfo(
            id: 'session-2',
            name: 'A very long task title that should wrap or ellipsize',
          ),
        ],
      ),
      AgentWorkspaceInfo(
        cwd: '/Users/test/projects/deepcodeUI',
        name: 'deepcodeUI',
        sessionCount: 1,
        sessions: const [
          AgentTaskInfo(id: 'session-3', name: 'Design the app'),
        ],
      ),
    ],
  );

  Widget build({
    required bool expanded,
    double width = 264,
    double scale = 1,
    ValueChanged<AgentTaskInfo>? onTask,
    AgentWorkspaceIndex? catalog,
    String? selectedTask,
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
          child: AgentSidebar(
            agentName: 'Agent Shell',
            accentHex: '#4F46E5',
            connected: true,
            expanded: expanded,
            canExpand: true,
            index: catalog ?? index,
            selection: WorkspaceSelection(
              cwd: '/Users/test/projects/agent_shell_mvp',
              workspaceName: 'agent_shell_mvp',
              sessionId: selectedTask ?? 'session-1',
            ),
            onToggle: () {},
            onBack: () {},
            onHome: () {},
            onNewTask: () {},
            onPickWorkspace: () {},
            onSelectWorkspace: (_) {},
            onSelectTask: (workspace, task) => onTask?.call(task),
          ),
        ),
      ),
    ),
  );

  testWidgets('expanded sidebar lists workspaces and tasks', (tester) async {
    AgentTaskInfo? picked;
    await tester.pumpWidget(
      build(expanded: true, onTask: (task) => picked = task),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('agent_shell_mvp'), findsWidgets);
    expect(find.text('Fix the workspace pane'), findsOneWidget);
    expect(find.text('New task'), findsOneWidget);

    await tester.tap(find.text('Fix the workspace pane'));
    expect(picked?.id, 'session-1');
  });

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
      AgentWorkspaceInfo(
        cwd: '/Users/test/projects/deepcodeUI',
        name: 'deepcodeUI',
        sessionCount: 1,
        sessions: const [
          AgentTaskInfo(id: 'session-3', name: 'Design the app'),
        ],
      ),
    ],
  );

  testWidgets('a long task list folds behind "Show all"', (tester) async {
    await tester.pumpWidget(build(expanded: true, catalog: longCatalog));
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
      build(expanded: true, catalog: longCatalog, selectedTask: 'long-15'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Task 15'), findsOneWidget);
    expect(find.text('Show all (15)'), findsNothing);
  });

  testWidgets('expanded sidebar survives 2x text at its fixed width', (
    tester,
  ) async {
    await tester.pumpWidget(build(expanded: true, scale: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact rail keeps icons without text overflow', (tester) async {
    await tester.pumpWidget(build(expanded: false, width: 64, scale: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('New task'), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsOneWidget);
  });
}
