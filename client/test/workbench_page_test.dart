import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:agent_shell_mvp/workbench/chrome/sidebar.dart';
import 'package:agent_shell_mvp/workbench/chrome/tab_strip.dart';
import 'package:agent_shell_mvp/workbench/views/composer.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// A session that remembers whether it was ended.
class TrackedSession extends FakeAgentSession {
  bool closed = false;

  @override
  Future<void> dispose() {
    closed = true;
    return super.dispose();
  }
}

const address = 'ws://127.0.0.1:8799/step';

/// StepCode as a saved mini app that points at one workspace and one task.
const presetApp = MiniApp(
  id: 'step',
  name: 'StepCode',
  kind: MiniAppKind.acp,
  accentHex: '#7C3AED',
  acp: AcpSpec(
    transport: AcpTransportKind.step,
    target: '$address?cwd=%2Fw%2Fone&session=s-1',
  ),
);

MiniApp claudeApp() => const MiniApp(
  id: 'claude',
  name: 'Claude Code',
  kind: MiniAppKind.acp,
  accentHex: '#D97706',
  acp: AcpSpec(transport: AcpTransportKind.claude, target: 'claude'),
);

/// What the bridge would say the agent remembers.
final catalog = AgentWorkspaceIndex(
  maxHosts: 3,
  workspaces: const [
    AgentWorkspaceInfo(
      cwd: '/w/one',
      name: 'one',
      sessionCount: 2,
      sessions: [
        AgentTaskInfo(id: 's-1', name: 'Design the app'),
        AgentTaskInfo(id: 's-2', name: 'Write it'),
      ],
    ),
    AgentWorkspaceInfo(
      cwd: '/w/two',
      name: 'two',
      sessionCount: 0,
      sessions: [],
    ),
  ],
);

/// How the workbench starts tasks: where, from what the user picks, and what
/// leaving does to the ones still running.
void main() {
  setUp(prepareWorkbenchTest);
  tearDown(endWorkbenchTest);

  late List<TrackedSession> sessions;
  setUp(() {
    sessions = [];
    WorkbenchPage.debugSessionFactory = (app, target) async {
      final session = TrackedSession();
      sessions.add(session);
      return session;
    };
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  Finder tabTitles() => find.descendant(
    of: find.byType(WorkbenchTabStrip),
    matching: find.byType(Text),
  );

  testWidgets('the first prompt is sent as soon as the session is in', (
    tester,
  ) async {
    await openWorkbench(
      tester,
      app: stepApp(),
      home: WorkbenchPage(app: stepApp(), initialPrompt: 'hello there'),
    );
    // The task starts running with the prompt, so it never settles: wait
    // for the prompt and let what follows it arrive.
    for (var i = 0; i < 40 && sessions.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(seconds: 1));

    expect(sessions.single.prompts, ['hello there']);
    // Sent is sent: it does not sit in the composer as if it were still to go.
    final composer = find.descendant(
      of: find.byType(TaskComposer),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(composer).controller?.text, isEmpty);
  });

  testWidgets(
    'a mini app pointing at a workspace and task opens exactly there',
    (tester) async {
      final targets = <String?>[];
      WorkbenchPage.debugSessionFactory = (app, target) async {
        targets.add(target);
        final session = TrackedSession();
        sessions.add(session);
        return session;
      };
      AgentWorkspaceClient.debugFetch = (target, {agent}) async => catalog;

      await openWorkbench(tester, app: presetApp, size: const Size(1440, 900));
      await settle(tester);

      expect(targets.single, '$address?cwd=%2Fw%2Fone&session=s-1');
      // The catalog names the task, so the tab does too.
      expect(tabTitles(), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WorkbenchTabStrip),
          matching: find.text('Design the app'),
        ),
        findsOneWidget,
      );
      // The sidebar lists the other task of the same workspace; picking it
      // opens a second task, as its own tab.
      await tester.tap(find.text('Write it'));
      await settle(tester);
      expect(sessions, hasLength(2));
      expect(targets.last, contains('session=s-2'));
      expect(tabTitles(), findsNWidgets(2));

      // Picking from the catalog a task that is already open brings it in
      // front, and opens nothing.
      await tester.tap(
        find
            .descendant(
              of: find.byType(SidebarRow),
              matching: find.text('Design the app'),
            )
            .last,
      );
      await settle(tester);
      expect(sessions, hasLength(2));
      expect(tabTitles(), findsNWidgets(2));
    },
  );

  testWidgets('backing out of the workspace picker leaves an empty workbench', (
    tester,
  ) async {
    AgentWorkspaceClient.debugFetch = (target, {agent}) async => catalog;
    await openWorkbench(
      tester,
      app: stepApp(),
      size: const Size(800, 1200),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const WorkbenchHolder()),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    // The workbench waits behind the picker, and waits with a spinner.
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));

    // With nothing to show, the agent's workspaces are asked for first.
    expect(find.byType(WorkbenchPage), findsOneWidget);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(sessions, isEmpty);

    await tester.tapAt(const Offset(400, 200));
    await tester.pumpAndSettle();
    expect(find.byType(WorkbenchPage), findsNothing);
  });

  testWidgets('an agent from the strip starts a task in the same workbench', (
    tester,
  ) async {
    await openWorkbench(
      tester,
      app: stepApp(),
      agents: [claudeApp()],
      size: const Size(1440, 900),
    );
    await settle(tester);

    await tester.tap(find.byTooltip('Claude Code'));
    await settle(tester);

    expect(sessions, hasLength(2));
    expect(tabTitles(), findsNWidgets(2));
    // The sidebar turned to the agent picked.
    expect(
      find.descendant(
        of: find.byType(WorkbenchSidebar),
        matching: find.text('Claude Code'),
      ),
      findsNWidgets(2),
      reason: 'its heading and the row of its open task',
    );
  });

  /// Ending a session waits on the event loop itself, which a widget test
  /// only reaches through this.
  Future<void> ended(WidgetTester tester) => tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 30)),
  );

  testWidgets('leaving with a task still running is asked about', (
    tester,
  ) async {
    await openWorkbench(
      tester,
      app: stepApp(),
      size: const Size(390, 844),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const WorkbenchHolder()),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await settle(tester);

    await tester.enterText(find.byType(TextField), 'hi');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    expect(sessions.single.prompts, ['hi']);

    // The way back asks first.
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(WorkbenchPage), findsOneWidget);
    expect(
      find.text(AppStrings.current.t('workbench.leaveTitle')),
      findsOneWidget,
    );

    await tester.tap(find.text(AppStrings.current.t('common.cancel')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(WorkbenchPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(AppStrings.current.t('workbench.leaveAction')));
    await tester.pumpAndSettle();
    expect(find.byType(WorkbenchPage), findsNothing);
    await ended(tester);
    expect(sessions.single.closed, isTrue);
  });

  testWidgets('leaving with nothing running just leaves', (tester) async {
    await openWorkbench(
      tester,
      app: stepApp(),
      size: const Size(390, 844),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const WorkbenchHolder()),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await settle(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.text(AppStrings.current.t('workbench.leaveTitle')),
      findsNothing,
    );
    expect(find.byType(WorkbenchPage), findsNothing);
    await ended(tester);
    expect(sessions.single.closed, isTrue);
  });
}

/// The page as a route of its own, for the tests that push it and leave it.
class WorkbenchHolder extends StatelessWidget {
  const WorkbenchHolder({super.key});

  @override
  Widget build(BuildContext context) => WorkbenchPage(app: stepApp());
}
