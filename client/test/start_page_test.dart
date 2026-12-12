import 'dart:convert';

import 'package:agent_shell_mvp/l10n/locale_controller.dart';
import 'package:agent_shell_mvp/main.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:agent_shell_mvp/workbench/recent_tasks.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// The start page: what was left open, and what to start of.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const web = MiniApp(
    id: 'example',
    name: 'Example',
    kind: MiniAppKind.web,
    accentHex: '#4F46E5',
    web: WebSpec(
      transport: WebTransportKind.direct,
      url: 'https://example.com/',
    ),
  );
  final step = stepApp();

  /// What the stand-in sessions were asked to start as.
  final targets = <String?>[];

  /// A task of StepCode left five minutes ago in the "app" workspace.
  RecentTask left({String agent = 'step', DateTime? at}) => RecentTask(
    agentId: agent,
    agentName: 'StepCode',
    cwd: '/work/app',
    workspaceName: 'app',
    sessionId: 's-1',
    title: 'Add the pull panel',
    lastUsed: at ?? DateTime.now().subtract(const Duration(minutes: 5)),
  );

  Future<void> pumpStart(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    List<RecentTask> recent = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'mini_apps_v2': jsonEncode([step.toJson(), web.toJson()]),
      RecentTasksStore.storageKey: jsonEncode([
        for (final task in recent) task.toJson(),
      ]),
    });
    final locale = LocaleController();
    await locale.load();
    await tester.pumpWidget(AgentShellApp(localeController: locale));
    await tester.pumpAndSettle();
  }

  setUp(() {
    prepareWorkbenchTest();
    targets.clear();
    WorkbenchPage.debugSessionFactory = (app, target) async {
      targets.add(target);
      return FakeAgentSession();
    };
  });
  tearDown(endWorkbenchTest);

  /// Lets the workbench open its task and the session answer.
  Future<void> opened(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('a task left open is listed, and opens where it was left', (
    tester,
  ) async {
    await pumpStart(tester, recent: [left()]);

    expect(find.text('Add the pull panel'), findsOneWidget);
    expect(find.text('StepCode · app'), findsOneWidget);
    expect(find.text('5 min ago'), findsOneWidget);

    await tester.tap(find.text('Add the pull panel'));
    await opened(tester);

    expect(find.byType(WorkbenchPage), findsOneWidget);
    final query = Uri.parse(targets.single!).queryParameters;
    expect(query['cwd'], '/work/app');
    expect(query['session'], 's-1');
  });

  testWidgets('with nothing to pick up the page says so', (tester) async {
    await pumpStart(tester);
    expect(find.text('Nothing to pick up yet'), findsOneWidget);
  });

  testWidgets('a task of an agent that is gone is not listed', (tester) async {
    await pumpStart(tester, recent: [left(agent: 'removed')]);

    expect(find.text('Add the pull panel'), findsNothing);
    expect(find.text('Nothing to pick up yet'), findsOneWidget);
  });

  testWidgets('a swipe takes a task off the list and leaves the task alone', (
    tester,
  ) async {
    await pumpStart(tester, recent: [left()]);

    await tester.drag(
      find.byKey(const ValueKey('recent-step|/work/app|s-1')),
      const Offset(-600, 0),
    );
    await tester.pumpAndSettle();

    expect(find.text('Add the pull panel'), findsNothing);
    expect(find.text('Nothing to pick up yet'), findsOneWidget);
    expect(targets, isEmpty, reason: 'the agent was not asked for anything');

    // It stays off: what is kept was written down.
    final kept = await RecentTasksStore.load();
    expect(kept.tasks, isEmpty);
  });

  testWidgets(
    'where there is room, what to pick up sits beside what to start',
    (tester) async {
      await pumpStart(tester, size: const Size(1440, 900), recent: [left()]);

      final task = tester.getRect(find.text('Add the pull panel'));
      final agents = tester.getRect(find.text('MINI APPS'));
      expect(task.right, lessThan(agents.left));
      expect(find.text('Example'), findsOneWidget);
      expect(find.text('Open-source licenses'), findsOneWidget);
    },
  );

  testWidgets('on a phone what to pick up comes before what to start', (
    tester,
  ) async {
    await pumpStart(tester, recent: [left()]);

    final task = tester.getRect(find.text('Add the pull panel'));
    final agents = tester.getRect(find.text('MINI APPS'));
    expect(task.bottom, lessThan(agents.top));
  });

  testWidgets('an agent starts a task in a workspace of its own', (
    tester,
  ) async {
    AgentWorkspaceClient.debugFetch = (target, {agent}) async =>
        const AgentWorkspaceIndex(
          workspaces: [
            AgentWorkspaceInfo(
              cwd: '/work/site',
              name: 'site',
              sessionCount: 0,
              sessions: [],
            ),
          ],
        );
    await pumpStart(tester);

    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('New task in a workspace…'));
    await tester.pumpAndSettle();

    // The agent's workspaces, as the workbench asks for them.
    await tester.tap(find.text('site'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New task'));
    await opened(tester);

    expect(find.byType(WorkbenchPage), findsOneWidget);
    final query = Uri.parse(targets.single!).queryParameters;
    expect(query['cwd'], '/work/site');
    expect(query['session'], isNull);
  });

  testWidgets('an agent out of reach opens the workbench, which asks itself', (
    tester,
  ) async {
    AgentWorkspaceClient.debugFetch = (target, {agent}) async =>
        throw Exception('out of reach');
    await pumpStart(tester);

    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('New task in a workspace…'));
    await opened(tester);

    expect(find.byType(WorkbenchPage), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(targets, [null]);
  });
}
