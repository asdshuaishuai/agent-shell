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
            index: index,
            selection: const WorkspaceSelection(
              cwd: '/Users/test/projects/agent_shell_mvp',
              workspaceName: 'agent_shell_mvp',
              sessionId: 'session-1',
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
