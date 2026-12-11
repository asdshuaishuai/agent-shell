import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/subagent.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/workbench/panes/changes_pane.dart';
import 'package:agent_shell_mvp/workbench/panes/output_pane.dart';
import 'package:agent_shell_mvp/workbench/panes/plan_pane.dart';
import 'package:agent_shell_mvp/workbench/panes/subagents_pane.dart';
import 'package:agent_shell_mvp/workbench/views/file_change_view.dart';
import 'package:agent_shell_mvp/workbench/workspace_change.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The workbench's panels: the task's changes, its tool calls, its subagents
/// and its plan, each where the shells dock them.
void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
  });

  final edited = WorkspaceFileChange(
    path: 'lib/main.dart',
    oldText: 'home: HomePage(),',
    newText: 'home: AgentShellHome(),',
  );
  // As the task lists them: newest first.
  const operations = [
    WorkspaceOperation(
      title: 'Run flutter test',
      status: 'inProgress',
      kind: 'execute',
    ),
    WorkspaceOperation(
      title: 'Edit lib/main.dart',
      status: 'completed',
      kind: 'edit',
    ),
  ];
  const subagents = [
    SubagentInfo(
      id: 'a',
      title: 'Audit the auth flow',
      status: SubagentStatus.running,
      prompt: 'Read the auth module and report risks',
      output: 'Two medium findings.',
      agentType: 'explore',
    ),
    SubagentInfo(
      id: 'b',
      title: 'Review the patch',
      status: SubagentStatus.completed,
      prompt: 'Look for regressions',
    ),
  ];

  /// A pane in a dock the size and text scale of [width] and [scale].
  Widget dock(
    Widget pane, {
    double width = 320,
    double height = 720,
    double scale = 1,
  }) => MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, height),
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, height: height, child: pane),
        ),
      ),
    ),
  );

  test('file changes derive status and line stats', () {
    expect(edited.status, WorkspaceFileStatus.modified);
    expect(edited.additions, 1);
    expect(edited.removals, 1);

    final added = WorkspaceFileChange(path: 'lib/new.dart', newText: 'a\nb');
    expect(added.status, WorkspaceFileStatus.added);
    expect(added.additions, 2);
    expect(added.removals, 0);

    final deleted = WorkspaceFileChange(
      path: 'lib/old.dart',
      oldText: 'gone',
      newText: '',
    );
    expect(deleted.status, WorkspaceFileStatus.deleted);
    expect(deleted.additions, 0);
    expect(deleted.removals, 1);
  });

  testWidgets('the changes pane lists files with what was added and removed', (
    tester,
  ) async {
    await tester.pumpWidget(dock(ChangesPane(files: [edited])));
    await tester.pumpAndSettle();

    expect(find.text('1 file'), findsOneWidget);
    expect(find.text('lib/main.dart'), findsOneWidget);
    // Once in the summary, once on the file.
    expect(find.text('+1'), findsNWidgets(2));
    expect(find.text('-1'), findsNWidgets(2));
    expect(find.text('Modified'), findsOneWidget);
  });

  testWidgets('a change opens where there is more room when asked', (
    tester,
  ) async {
    WorkspaceFileChange? opened;
    await tester.pumpWidget(
      dock(ChangesPane(files: [edited], onOpenFile: (file) => opened = file)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Open diff'));
    expect(opened, same(edited));
  });

  testWidgets('a file tile switches to before/after panes', (tester) async {
    await tester.pumpWidget(dock(ChangesPane(files: [edited])));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Before / After'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);
    expect(find.textContaining('HomePage()'), findsWidgets);
    expect(find.textContaining('AgentShellHome()'), findsWidgets);
  });

  testWidgets('a diff of its own fills what it is given and can be closed', (
    tester,
  ) async {
    var closed = 0;
    await tester.pumpWidget(
      dock(
        FileDiffView(file: edited, onClose: () => closed += 1),
        width: 390,
        height: 400,
      ),
    );
    await tester.pumpAndSettle();

    // Narrow, the file is named by itself, and by where it is under that.
    expect(find.text('main.dart'), findsOneWidget);
    expect(find.text('lib'), findsOneWidget);
    expect(find.text('lib/main.dart'), findsNothing);
    expect(find.textContaining('AgentShellHome()'), findsWidgets);

    await tester.tap(find.byTooltip('Close'));
    expect(closed, 1);

    await tester.pumpWidget(
      dock(FileDiffView(file: edited), width: 900, height: 400),
    );
    await tester.pumpAndSettle();
    expect(find.text('lib/main.dart'), findsOneWidget);
  });

  testWidgets('the output pane lists calls oldest first, as a log reads', (
    tester,
  ) async {
    await tester.pumpWidget(dock(OutputPane(operations: operations)));
    await tester.pumpAndSettle();

    final edit = tester.getTopLeft(find.text('Edit lib/main.dart'));
    final run = tester.getTopLeft(find.text('Run flutter test'));
    expect(edit.dy, lessThan(run.dy));
    expect(find.textContaining('Completed'), findsOneWidget);
    expect(find.textContaining('Running'), findsOneWidget);
  });

  testWidgets('subagents open to their prompt and result', (tester) async {
    await tester.pumpWidget(dock(SubagentsPane(subagents: subagents)));
    await tester.pumpAndSettle();

    expect(find.text('Audit the auth flow'), findsOneWidget);
    expect(find.textContaining('Read the auth module'), findsNothing);

    await tester.tap(find.text('Audit the auth flow'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Read the auth module'), findsWidgets);
    expect(find.textContaining('Two medium findings'), findsWidgets);
  });

  testWidgets('asking for the same subagent again returns to its card', (
    tester,
  ) async {
    Widget pane(int revision) => dock(
      SubagentsPane(
        subagents: subagents,
        focusedId: 'b',
        focusRevision: revision,
      ),
    );

    await tester.pumpWidget(pane(1));
    await tester.pumpAndSettle();
    // A focus request lands with the card expanded.
    expect(find.textContaining('Look for regressions'), findsOneWidget);

    await tester.tap(find.text('Review the patch'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Look for regressions'), findsNothing);

    await tester.pumpWidget(pane(2));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Look for regressions'),
      findsOneWidget,
      reason: 'the same card is focused again',
    );
  });

  testWidgets('the plan pane says how much is done and lists its steps', (
    tester,
  ) async {
    const plan = [
      AcpPlanEntry(content: 'Read the code', status: 'completed', priority: ''),
      AcpPlanEntry(
        content: 'Write the test',
        status: 'inProgress',
        priority: 'high',
      ),
      AcpPlanEntry(content: 'Clean up', status: 'pending', priority: ''),
    ];
    await tester.pumpWidget(dock(PlanPane(plan: plan)));
    await tester.pumpAndSettle();

    expect(find.text('1 of 3 done'), findsOneWidget);
    expect(find.text('Read the code'), findsOneWidget);
    expect(find.text('Write the test'), findsOneWidget);
    expect(find.text('Clean up'), findsOneWidget);
    expect(find.text('High'), findsOneWidget);
  });

  testWidgets('a panel with nothing to show says what will be there', (
    tester,
  ) async {
    await tester.pumpWidget(
      dock(
        Column(
          children: [
            Expanded(child: ChangesPane(files: const [])),
            Expanded(child: OutputPane(operations: const [])),
            Expanded(child: SubagentsPane(subagents: const [])),
            const Expanded(child: PlanPane(plan: [])),
          ],
        ),
        height: 1200,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No file changes yet'), findsOneWidget);
    expect(find.text('No operations yet'), findsOneWidget);
    expect(find.text('No subagents yet'), findsOneWidget);
    expect(find.text('No plan yet'), findsOneWidget);
  });

  testWidgets('a panel too short for the explanation gives its title only', (
    tester,
  ) async {
    // The panel under a conversation can be dragged down to 120pt.
    await tester.pumpWidget(
      dock(
        Column(
          children: [
            Expanded(child: OutputPane(operations: const [])),
            Expanded(
              child: ChangesPane(
                files: [
                  WorkspaceFileChange(
                    path: 'a.dart',
                    oldText: 'x',
                    newText: 'y',
                  ),
                ],
              ),
            ),
          ],
        ),
        height: 240,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('No operations yet'), findsOneWidget);
  });

  testWidgets('every panel fits a 320pt dock at 2x text', (tester) async {
    const longPath =
        'lib/features/agent_chat/presentation/widgets/'
        'a_very_long_file_name_that_should_ellipsize.dart';
    await tester.pumpWidget(
      dock(
        Column(
          children: [
            Expanded(
              child: ChangesPane(
                files: [
                  WorkspaceFileChange(
                    path: longPath,
                    oldText: 'before',
                    newText: 'after',
                  ),
                  WorkspaceFileChange(
                    path: 'lib/main.dart',
                    newText: 'home: AgentShellHome(),',
                  ),
                ],
              ),
            ),
            Expanded(
              child: OutputPane(
                operations: const [
                  WorkspaceOperation(
                    title: 'A long operation with enough text to wrap in a narrow pane',
                    status: 'inProgress',
                    kind: 'execute',
                  ),
                ],
              ),
            ),
            Expanded(child: SubagentsPane(subagents: subagents)),
            const Expanded(
              child: PlanPane(
                plan: [
                  AcpPlanEntry(
                    content: 'A step with enough text to wrap around',
                    status: 'pending',
                    priority: 'high',
                  ),
                ],
              ),
            ),
          ],
        ),
        height: 900,
        scale: 2,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Open what can be opened: the details have to fit too.
    await tester.tap(find.text('Audit the auth flow'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
