import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/subagent.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/widgets/workspace_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
  });

  test('file changes derive status and line stats', () {
    final modified = WorkspaceFileChange(
      path: 'lib/main.dart',
      oldText: 'home: HomePage(),',
      newText: 'home: AgentShellHome(),',
    );
    expect(modified.status, WorkspaceFileStatus.modified);
    expect(modified.additions, 1);
    expect(modified.removals, 1);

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

  testWidgets('workspace panel switches from changes to activity', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 460,
            height: 820,
            child: WorkspacePanel(
              files: [
                WorkspaceFileChange(
                  path: 'lib/main.dart',
                  oldText: 'home: HomePage(),',
                  newText: 'home: AgentShellHome(),',
                ),
              ],
              operations: const [
                WorkspaceOperation(
                  title: 'Edit lib/main.dart',
                  status: 'completed',
                  kind: 'edit',
                ),
                WorkspaceOperation(
                  title: 'Run flutter test',
                  status: 'inProgress',
                  kind: 'execute',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Workspace'), findsOneWidget);
    expect(find.text('lib/main.dart'), findsOneWidget);
    expect(find.text('+1'), findsNWidgets(2));
    expect(find.text('-1'), findsNWidgets(2));

    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();

    expect(find.text('Edit lib/main.dart'), findsOneWidget);
    expect(find.text('Run flutter test'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.text('Running'), findsOneWidget);
  });

  testWidgets('asking for the same subagent again returns to its card', (
    tester,
  ) async {
    const subagents = [
      SubagentInfo(
        id: 'a',
        title: 'Audit the auth flow',
        status: SubagentStatus.completed,
        prompt: 'Read the auth module',
      ),
      SubagentInfo(
        id: 'b',
        title: 'Review the patch',
        status: SubagentStatus.completed,
        prompt: 'Look for regressions',
      ),
    ];
    Widget panel({String? focused, int revision = 0}) => MaterialApp(
      theme: buildAppTheme(Brightness.light),
      home: Scaffold(
        body: SizedBox(
          width: 460,
          height: 820,
          child: WorkspacePanel(
            files: [
              WorkspaceFileChange(
                path: 'lib/main.dart',
                oldText: 'a',
                newText: 'b',
              ),
            ],
            operations: const [],
            subagents: subagents,
            focusedSubagentId: focused,
            focusRevision: revision,
          ),
        ),
      ),
    );

    await tester.pumpWidget(panel());
    await tester.pumpAndSettle();
    expect(find.text('lib/main.dart'), findsOneWidget);

    await tester.pumpWidget(panel(focused: 'b', revision: 1));
    await tester.pumpAndSettle();
    // A focus request lands on the activity tab with the card expanded.
    expect(find.textContaining('Look for regressions'), findsOneWidget);

    await tester.tap(find.text('Changes'));
    await tester.pumpAndSettle();
    expect(find.text('lib/main.dart'), findsOneWidget);

    await tester.pumpWidget(panel(focused: 'b', revision: 2));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Look for regressions'),
      findsOneWidget,
      reason: 'the same card is focused again',
    );
  });

  testWidgets('workspace panel fits a 320pt pane', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 720,
            child: WorkspacePanel(
              files: [
                WorkspaceFileChange(
                  path:
                      'lib/features/agent_chat/presentation/widgets/'
                      'a_very_long_file_name_that_should_ellipsize.dart',
                  oldText: 'before',
                  newText: 'after',
                ),
                WorkspaceFileChange(
                  path: 'lib/main.dart',
                  newText: 'home: AgentShellHome(),',
                ),
              ],
              operations: const [
                WorkspaceOperation(
                  title:
                      'A long operation title that should wrap or ellipsize '
                      'inside a narrow pane',
                  status: 'inProgress',
                  kind: 'execute',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('workspace panel tolerates 2x text at 320pt', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 720),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: SizedBox(
              width: 320,
              height: 720,
              child: WorkspacePanel(
                files: [
                  WorkspaceFileChange(
                    path: 'lib/main.dart',
                    oldText: 'before',
                    newText: 'after',
                  ),
                ],
                operations: const [
                  WorkspaceOperation(
                    title: 'A long operation with enough text to wrap',
                    status: 'inProgress',
                    kind: 'execute',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('file tile switches to before/after panes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 720,
            child: WorkspacePanel(
              files: [
                WorkspaceFileChange(
                  path: 'lib/main.dart',
                  oldText: 'home: HomePage(),',
                  newText: 'home: AgentShellHome(),',
                ),
              ],
              operations: const [],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Before / After'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Before'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);
    expect(find.textContaining('HomePage()'), findsWidgets);
    expect(find.textContaining('AgentShellHome()'), findsWidgets);
  });

  testWidgets('activity tab shows expandable subagent details', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: SizedBox(
            width: 460,
            height: 820,
            child: WorkspacePanel(
              files: const [],
              operations: const [],
              subagents: const [
                SubagentInfo(
                  id: 'sub-1',
                  title: 'Audit the auth flow',
                  status: SubagentStatus.running,
                  prompt: 'Read the auth module and report risks',
                  output: 'Two medium findings.',
                  agentType: 'explore',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(find.text('SUBAGENTS'), findsOneWidget);
    expect(find.text('Audit the auth flow'), findsOneWidget);

    await tester.tap(find.text('Audit the auth flow'));
    await tester.pumpAndSettle();
    expect(find.text('PROMPT'), findsOneWidget);
    expect(find.textContaining('Read the auth module'), findsWidgets);
    expect(find.textContaining('Two medium findings'), findsWidgets);
  });

  testWidgets('workspace panel shows empty guidance', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: const Scaffold(
          body: SizedBox(
            width: 460,
            height: 820,
            child: WorkspacePanel(files: [], operations: []),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No file changes yet'), findsOneWidget);
    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(find.text('No operations yet'), findsOneWidget);
  });
}
