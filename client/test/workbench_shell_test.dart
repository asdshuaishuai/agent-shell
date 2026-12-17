import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/ui/app_widgets.dart';
import 'package:agent_shell_mvp/workbench/chrome/activity_bar.dart';
import 'package:agent_shell_mvp/workbench/chrome/all_agents_sidebar.dart';
import 'package:agent_shell_mvp/workbench/chrome/sidebar.dart';
import 'package:agent_shell_mvp/workbench/chrome/status_bar.dart';
import 'package:agent_shell_mvp/workbench/chrome/tab_strip.dart';
import 'package:agent_shell_mvp/workbench/shell/compact_workbench_shell.dart';
import 'package:agent_shell_mvp/workbench/shell/wide_workbench_shell.dart';
import 'package:agent_shell_mvp/workbench/views/composer.dart';
import 'package:agent_shell_mvp/workbench/views/file_change_view.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

MiniApp claudeApp() => const MiniApp(
  id: 'claude',
  name: 'Claude Code',
  kind: MiniAppKind.acp,
  accentHex: '#D97706',
  acp: AcpSpec(transport: AcpTransportKind.claude, target: 'claude'),
);

/// A tool call that changed one file.
AcpToolCall editOf(String path) => AcpToolCall(
  toolCallId: 'edit-$path',
  title: 'Edit $path',
  status: 'completed',
  kind: 'edit',
  diffs: [AcpDiff(path: path, oldText: 'before', newText: 'after')],
);

const permission = AcpPermissionRequest(
  id: 'perm-1',
  toolName: 'Run the deployment',
  options: [
    AcpPermissionOption(id: 'allow', name: 'Allow once', kind: 'allow_once'),
    AcpPermissionOption(id: 'reject', name: 'Reject', kind: 'reject_once'),
  ],
);

void main() {
  setUp(prepareWorkbenchTest);
  tearDown(endWorkbenchTest);

  /// One stand-in session per task, in the order they were opened.
  late List<FakeAgentSession> sessions;
  setUp(() {
    sessions = [];
    WorkbenchPage.debugSessionFactory = (app, target) async {
      final session = FakeAgentSession();
      sessions.add(session);
      return session;
    };
  });

  /// Lets everything that follows a task being opened finish: the frame, the
  /// scroll, and the sidebar reading the agent's catalog again.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  Finder tabs() => find.descendant(
    of: find.byType(WorkbenchTabStrip),
    matching: find.byTooltip('Close'),
  );

  Finder panel() => find.byType(PanelFrame);

  group('on a desktop', () {
    testWidgets('a window has agents, tasks, the conversation and its panels', (
      tester,
    ) async {
      await openWorkbench(
        tester,
        app: stepApp(),
        agents: [claudeApp()],
        size: const Size(1440, 900),
      );
      await settle(tester);

      expect(find.byType(WideWorkbenchShell), findsOneWidget);
      // The strip of agents, and the cross-agent sidebar overview.
      expect(find.byTooltip('StepCode'), findsOneWidget);
      expect(find.byTooltip('Claude Code'), findsOneWidget);
      expect(find.byType(AllAgentsSidebar), findsOneWidget);
      expect(find.text('All agents'), findsOneWidget);
      expect(find.text('StepCode'), findsNWidgets(4));
      expect(find.text('New task'), findsOneWidget);
      // One tab, one conversation, one composer.
      expect(tabs(), findsOneWidget);
      expect(find.byType(TaskComposer), findsOneWidget);
      expect(find.byType(WorkbenchStatusBar), findsOneWidget);
      expect(find.text(AppStrings.current.t('acp.connected')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the side panel fits from 1180 wide and gives way below', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(1180, 800));
      await settle(tester);
      expect(find.text(AppStrings.current.t('workspace.plan')), findsWidgets);
      expect(find.byTooltip('Hide plan and details'), findsOneWidget);

      await openWorkbench(tester, app: stepApp(), size: const Size(1100, 760));
      await settle(tester);
      expect(find.text(AppStrings.current.t('workspace.plan')), findsNothing);
      expect(find.byTooltip('Show plan and details'), findsNothing);
      expect(find.byType(Splitter), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a small window keeps the conversation its share', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(900, 640));
      await settle(tester);

      expect(find.byType(WideWorkbenchShell), findsOneWidget);
      final conversation = tester.getRect(find.byType(TaskComposer));
      expect(conversation.width, greaterThanOrEqualTo(480));
      // The panel under the conversation opens, and closes again.
      await tester.tap(find.byTooltip('Show output and changes'));
      await settle(tester);
      expect(find.text('Output'), findsOneWidget);
      expect(
        find.text(AppStrings.current.t('workspace.noLogs')),
        findsOneWidget,
      );
      expect(tester.getRect(find.byType(TaskComposer)).height, lessThan(120));

      await tester.tap(find.byTooltip('Hide output and changes'));
      await settle(tester);
      expect(find.text('Output'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('two tasks are two tabs, each keeping what was typed', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'first draft');

      await tester.tap(find.byTooltip('New task'));
      await settle(tester);

      expect(sessions, hasLength(2));
      expect(tabs(), findsNWidgets(2));
      String draft() =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      expect(draft(), isEmpty, reason: 'the new task starts blank');

      // Back to the first tab: what was typed there is still waiting.
      await tester.tap(
        find
            .descendant(
              of: find.byType(WorkbenchTabStrip),
              matching: find.text('StepCode'),
            )
            .first,
      );
      await settle(tester);
      expect(draft(), 'first draft');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a change opens in a tab of its own, next to its task', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
      await settle(tester);
      sessions.single.emit(editOf('lib/a.dart'));
      await settle(tester);

      await tester.tap(find.byTooltip('Show output and changes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Changes'));
      await tester.pumpAndSettle();
      expect(find.text('lib/a.dart'), findsOneWidget);

      await tester.tap(find.byTooltip('Open diff'));
      await tester.pumpAndSettle();

      expect(tabs(), findsNWidgets(2));
      expect(find.byType(FileDiffView), findsOneWidget);
      expect(find.byType(TaskComposer), findsNothing);

      // Closing it is back to the conversation.
      await tester.tap(tabs().last);
      await tester.pumpAndSettle();
      expect(find.byType(FileDiffView), findsNothing);
      expect(find.byType(TaskComposer), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a task waiting in the background is marked on its tab', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
      await settle(tester);
      await tester.tap(find.byTooltip('New task'));
      await settle(tester);

      sessions.first.emit(permission);
      await settle(tester);

      final mark = find.descendant(
        of: find.byType(WorkbenchTabStrip),
        matching: find.byIcon(Icons.priority_high_rounded),
      );
      expect(mark, findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(WorkbenchTabStrip),
          matching: find.byTooltip(
            'StepCode\n${AppStrings.current.t('workbench.waitingHint')}\n'
            '${AppStrings.current.t('workbench.splitHint', args: {'modifier': 'Alt'})}',
          ),
        ),
        findsOneWidget,
      );
      // The line under the workbench counts it, and leads there.
      expect(find.text('1 waiting'), findsOneWidget);
      await tester.tap(find.text('1 waiting'));
      await settle(tester);
      expect(find.textContaining('Run the deployment'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a request nobody answered in time stops marking its task', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
      await settle(tester);
      sessions.first.emit(permission);
      await settle(tester);
      final line = AppStrings.current.t('workbench.waitingHint');
      expect(find.text(line), findsOneWidget);

      // The agent gives the request up: its turn ends without an answer.
      sessions.first.emit(const AcpPermissionClosed('perm-1'));
      await settle(tester);

      expect(find.text(line), findsNothing);
      // What is left of the request says so, and offers nothing to press.
      expect(
        find.text(
          AppStrings.current.t(
            'acp.permissionClosed',
            args: {'tool': 'Run the deployment'},
          ),
        ),
        findsOneWidget,
      );
      expect(find.text('Allow once'), findsNothing);
      expect(find.text('Reject'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('closing a task that still runs is asked about', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
      await settle(tester);
      await tester.enterText(find.byType(TextField), 'hi');
      // The send button only wakes once the text is on screen.
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      // A running task spins, on its tab and in the status bar: nothing
      // settles until it is done.
      await tester.pump(const Duration(milliseconds: 400));
      expect(sessions.single.prompts, ['hi']);

      await tester.tap(tabs());
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text(AppStrings.current.t('workbench.closeTitle')),
        findsOneWidget,
      );

      await tester.tap(find.text(AppStrings.current.t('common.cancel')));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tabs(), findsOneWidget);

      await tester.tap(tabs());
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(
        find.text(AppStrings.current.t('workbench.closeAction')),
      );
      await settle(tester);
      expect(tabs(), findsNothing);
      expect(
        find.text(AppStrings.current.t('workbench.noTasks')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('on a phone', () {
    testWidgets('the task, its composer and the panel above it', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(390, 844));
      await settle(tester);

      expect(find.byType(CompactWorkbenchShell), findsOneWidget);
      expect(
        find.byTooltip(AppStrings.current.t('workbench.menu')),
        findsOneWidget,
      );
      expect(find.byType(WorkbenchTabStrip), findsNothing);
      expect(find.byType(TaskComposer), findsOneWidget);
      expect(
        tester.getRect(find.byType(TaskComposer)).bottom,
        closeTo(844, 1),
        reason: 'the composer is the last thing on the screen',
      );
      // Closed, the panel is its row of tabs and no more.
      expect(tester.getSize(panel()).height, 44);
      expect(
        find.byTooltip(AppStrings.current.t('workbench.expandPanel')),
        findsOneWidget,
      );

      // Choosing a tab from that row opens the panel halfway.
      await tester.tap(
        find.byTooltip(AppStrings.current.t('workspace.changes')),
      );
      await tester.pumpAndSettle();
      final half = tester.getSize(panel()).height;
      expect(half, greaterThan(300));
      expect(half, lessThan(450));
      expect(
        find.text(AppStrings.current.t('workspace.noChanges')),
        findsOneWidget,
      );

      // From there the handle opens it further.
      await tester.tap(
        find.byTooltip(AppStrings.current.t('workbench.collapsePanel')),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(panel()).height, greaterThan(half));

      // Dragging it down closes it.
      await tester.drag(find.byType(PanelTabs), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(tester.getSize(panel()).height, 44);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a change covers the screen but leaves the composer', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(390, 844));
      await settle(tester);
      sessions.single.emit(editOf('lib/a.dart'));
      await settle(tester);

      await tester.tap(
        find.byTooltip(AppStrings.current.t('workspace.changes')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open diff'));
      await tester.pumpAndSettle();

      expect(find.byType(FileDiffView), findsOneWidget);
      expect(find.byType(TaskComposer), findsOneWidget);
      expect(
        tester.getRect(find.byType(TaskComposer)).bottom,
        closeTo(844, 1),
        reason: 'the agent stays reachable under the diff',
      );
      expect(
        tester.getRect(find.byType(FileDiffView)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(TaskComposer)).top + 1),
      );

      await tester.tap(find.byTooltip(AppStrings.current.t('common.close')));
      await tester.pumpAndSettle();
      expect(find.byType(FileDiffView), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the keyboard puts the panel away', (tester) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(390, 844));
      await settle(tester);
      await tester.tap(
        find.byTooltip(AppStrings.current.t('workspace.changes')),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(panel()).height, greaterThan(300));

      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(panel(), findsNothing);
      expect(
        tester.getRect(find.byType(TaskComposer)).bottom,
        closeTo(508, 1),
        reason: 'the composer sits on the keyboard',
      );

      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.getSize(panel()).height, greaterThan(300));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the drawer holds every task and agent, and starts tasks', (
      tester,
    ) async {
      await openWorkbench(
        tester,
        app: stepApp(),
        agents: [claudeApp()],
        size: const Size(390, 844),
      );
      await settle(tester);

      await tester.tap(find.byTooltip(AppStrings.current.t('workbench.menu')));
      await tester.pumpAndSettle();
      expect(find.byType(AllAgentsSidebar), findsOneWidget);
      expect(find.text('Claude Code'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AllAgentsSidebar),
          matching: find.textContaining('StepCode'),
        ),
        findsWidgets,
      );

      await tester.tap(find.text('New task'));
      await settle(tester);
      expect(sessions, hasLength(2));

      // The title is the way from one task to the other.
      await tester.tap(find.text('StepCode'));
      await tester.pumpAndSettle();
      expect(find.byType(OpenTaskRow), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(OpenTaskRow).last,
          matching: find.byIcon(Icons.chat_bubble_outline_rounded),
        ),
        findsOneWidget,
        reason: 'the task opened first is a row of the list, to be picked',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a small phone, and a tablet held either way, fit', (
      tester,
    ) async {
      await openWorkbench(tester, app: stepApp(), size: const Size(320, 568));
      await settle(tester);
      expect(find.byType(CompactWorkbenchShell), findsOneWidget);
      sessions.single.emit(editOf('lib/a.dart'));
      await settle(tester);
      await tester.tap(
        find.byTooltip(AppStrings.current.t('workspace.changes')),
      );
      await tester.pumpAndSettle();
      // Once in the panel's list, once over the tool call in the transcript.
      expect(find.text('lib/a.dart'), findsNWidgets(2));
      expect(tester.takeException(), isNull);

      // A tablet in portrait is a phone; sideways it is a desktop.
      await openWorkbench(tester, app: stepApp(), size: const Size(768, 1024));
      await settle(tester);
      expect(find.byType(CompactWorkbenchShell), findsOneWidget);

      await openWorkbench(tester, app: stepApp(), size: const Size(1024, 768));
      await settle(tester);
      expect(find.byType(WideWorkbenchShell), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tablet held sideways keeps clear of what the system draws', (
      tester,
    ) async {
      // A tablet in landscape: the status bar above, the home indicator
      // below. Neither may lie over the workbench, and nothing may move for
      // a desktop window, where there is neither.
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
      addTearDown(tester.view.reset);
      await openWorkbench(tester, app: stepApp(), size: const Size(1180, 820));
      await settle(tester);

      expect(tester.getTopLeft(find.byType(ActivityBar)).dy, 24);
      expect(tester.getTopLeft(find.byType(WorkbenchTabStrip)).dy, 24);
      expect(tester.getBottomLeft(find.byType(WorkbenchStatusBar)).dy, 800);
      expect(tester.takeException(), isNull);
    });
  });
}
