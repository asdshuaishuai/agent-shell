import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/ui/app_widgets.dart';
import 'package:agent_shell_mvp/workbench/chrome/status_bar.dart';
import 'package:agent_shell_mvp/workbench/chrome/tab_strip.dart';
import 'package:agent_shell_mvp/workbench/layout_store.dart';
import 'package:agent_shell_mvp/workbench/views/composer.dart';
import 'package:agent_shell_mvp/workbench/views/conversation_view.dart';
import 'package:agent_shell_mvp/workbench/views/file_change_view.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

/// Two tasks side by side on a desk, and what each keeps for itself.
void main() {
  setUp(prepareWorkbenchTest);
  tearDown(endWorkbenchTest);

  const desk = Size(1440, 900);
  const hint = 'Alt-click to show beside';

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

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  /// Opens two tasks of StepCode. The second is in front.
  Future<void> openTwo(WidgetTester tester, {Size size = desk}) async {
    await openWorkbench(tester, app: stepApp(), size: size);
    await settle(tester);
    await tester.tap(find.byTooltip('New task'));
    await settle(tester);
  }

  Finder composers() => find.byType(TaskComposer);
  Finder fields() => find.byType(TextField);
  Finder panes() => find.byType(ConversationView);

  /// The tabs whose tooltip says how they can go beside.
  Finder hints() => find.byWidgetPredicate(
    (widget) => widget is Tooltip && (widget.message ?? '').contains(hint),
  );

  /// The first tab: the task opened first, the one that goes beside.
  Finder firstTab() => find
      .descendant(
        of: find.byType(WorkbenchTabStrip),
        matching: find.text('StepCode'),
      )
      .first;

  double widthOf(WidgetTester tester, Finder finder) =>
      tester.getSize(finder).width;

  String draftOf(WidgetTester tester, int pane) =>
      tester.widget<TextField>(fields().at(pane)).controller!.text;

  /// Where a pane's transcript is scrolled to.
  ScrollPosition? placeOf(WidgetTester tester, int pane) {
    final finder = find.descendant(
      of: panes().at(pane),
      matching: find.byWidgetPredicate(
        (widget) => widget is ListView && widget.controller != null,
      ),
    );
    final controller = tester.widget<ListView>(finder).controller!;
    return controller.hasClients ? controller.position : null;
  }

  /// Asks for a tab to be shown beside the one in front, with the option key.
  Future<void> optionClick(WidgetTester tester, Finder finder) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.tap(finder, kind: PointerDeviceKind.mouse);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await settle(tester);
  }

  /// A key with the workbench's modifier held.
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  Finder inStatus(String text) => find.descendant(
    of: find.byType(WorkbenchStatusBar),
    matching: find.text(text),
  );

  /// Says a good deal in the task of [session], more than fills a pane.
  void talk(FakeAgentSession session) {
    for (var i = 0; i < 40; i++) {
      session.emit(AcpTextChunk('Paragraph $i ${'word ' * 60}\n\n'));
    }
  }

  testWidgets('a tab asked for with the option key is shown beside', (
    tester,
  ) async {
    await openTwo(tester);
    await tester.enterText(fields(), 'second draft');
    await tester.pump();
    // Where two fit, a tab says how it can be shown beside.
    expect(hints(), findsNWidgets(2));

    await optionClick(tester, firstTab());

    expect(composers(), findsNWidgets(2));
    final front = tester.getRect(panes().first);
    final beside = tester.getRect(panes().last);
    expect(front.left, lessThan(beside.left));
    expect(front.right, lessThanOrEqualTo(beside.left));
    expect([
      front.width,
      beside.width,
    ], everyElement(greaterThanOrEqualTo(480)));
    // Each keeps what was typed to it.
    expect(draftOf(tester, 0), 'second draft');
    expect(draftOf(tester, 1), isEmpty);
    // The pane beside says which task it is; the one beside already is not
    // offered to go beside again.
    expect(find.byTooltip('Swap the two panes'), findsOneWidget);
    expect(hints(), findsOneWidget);
    expect(find.byTooltip('Stop showing beside'), findsNWidgets(2));

    // Asked for again the same way, it is let go of, and nothing came in
    // front on that account.
    await optionClick(tester, firstTab());
    expect(composers(), findsOneWidget);
    expect(draftOf(tester, 0), 'second draft');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the edge between the two moves, and each keeps a width', (
    tester,
  ) async {
    // Remembered where a pane would be too narrow: put where both fit.
    WorkbenchPage.debugLayoutStore = LayoutStore.withLayout(
      const WorkbenchLayout(splitFraction: 0.2),
    );
    await openTwo(tester);
    await optionClick(tester, firstTab());

    // A finger's handle on this test's platform: every edge is that wide.
    final handle = Splitter.thicknessOf(
      tester.element(find.byType(WorkbenchTabStrip)),
    );
    // The main area, less the edge between the two panes.
    final room =
        desk.width - 48 - WorkbenchLayout.defaultSidebarWidth - 2 * handle;
    expect(widthOf(tester, panes().first), closeTo(480, 0.5));
    expect(widthOf(tester, panes().last), closeTo(room - 480, 0.5));

    // The edge between the panes, not the one of the sidebar.
    final edges = find.byWidgetPredicate(
      (widget) => widget is Splitter && widget.axis == Axis.vertical,
    );
    expect(edges, findsNWidgets(2));
    final edge = edges.last;
    final store = WorkbenchPage.debugLayoutStore!;

    await tester.drag(edge, const Offset(60, 0));
    await tester.pumpAndSettle();
    // What counts is the drag once the pointer is moving: not its first
    // stretch, which only tells a drag from a touch.
    final moved = 60 - kDragSlopDefault;
    expect(widthOf(tester, panes().first), closeTo(480 + moved, 1));
    expect(widthOf(tester, panes().last), closeTo(room - 480 - moved, 1));
    expect(
      store.layout.splitFraction,
      closeTo((480 + moved) / room, 0.001),
      reason: 'kept for next time',
    );

    // However far it is dragged, neither gives up a conversation's width.
    await tester.drag(edge, const Offset(2000, 0));
    await tester.pumpAndSettle();
    expect(widthOf(tester, panes().last), closeTo(480, 0.5));
    expect(widthOf(tester, panes().first), closeTo(room - 480, 0.5));

    // A double-click on the edge puts it back to even.
    await tester.tap(edge);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(edge);
    await tester.pumpAndSettle();
    expect(store.layout.splitFraction, 0.5);
    expect(widthOf(tester, panes().first), closeTo(room / 2, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the two change places, and one is let go of for the other', (
    tester,
  ) async {
    await openTwo(tester);
    await tester.enterText(fields(), 'second draft');
    await tester.pump();
    await optionClick(tester, firstTab());
    await tester.enterText(fields().last, 'first draft');
    await tester.pump();

    await tester.tap(find.byTooltip('Swap the two panes'));
    await settle(tester);
    expect(
      draftOf(tester, 0),
      'first draft',
      reason: 'the task beside is in front',
    );
    expect(draftOf(tester, 1), 'second draft');

    // Let go of the pane beside while the user is at the one in front: that
    // one stays.
    await tester.tap(find.byTooltip('Stop showing beside').last);
    await settle(tester);
    expect(composers(), findsOneWidget);
    expect(draftOf(tester, 0), 'first draft');

    // Let go of it while the user is in it: the task they are at stays.
    await tester.tap(find.byTooltip('Show beside'));
    await settle(tester);
    expect(composers(), findsNWidgets(2));
    await tester.tap(fields().last);
    await tester.pump();
    await tester.tap(find.byTooltip('Stop showing beside').last);
    await settle(tester);
    expect(composers(), findsOneWidget);
    expect(draftOf(tester, 0), 'second draft');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the pane the user is in is the one the workbench talks about', (
    tester,
  ) async {
    await openWorkbench(
      tester,
      app: stepApp(),
      agents: [claudeApp()],
      size: desk,
    );
    await settle(tester);
    // A task of Claude Code comes in front; the one of StepCode beside it.
    await tester.tap(find.byTooltip('Claude Code'));
    await settle(tester);
    await tester.enterText(fields(), 'for Claude');
    await tester.pump();
    await tester.tap(find.byTooltip('Show beside'));
    await settle(tester);
    expect(composers(), findsNWidgets(2));
    expect(inStatus('Claude Code'), findsOneWidget);
    expect(inStatus('StepCode'), findsNothing);

    // Going into the pane beside, its task is what the status line is about.
    await tester.tap(fields().last);
    await tester.pump();
    expect(inStatus('StepCode'), findsOneWidget);
    expect(inStatus('Claude Code'), findsNothing);

    // So it is the task the keys act on: the one the user is at is closed.
    await press(tester, LogicalKeyboardKey.keyW);
    await settle(tester);
    expect(composers(), findsOneWidget);
    expect(draftOf(tester, 0), 'for Claude');
    expect(
      find.descendant(
        of: find.byType(WorkbenchTabStrip),
        matching: find.byTooltip('Close'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a change opened from the pane beside stays beside', (
    tester,
  ) async {
    await openTwo(tester);
    await optionClick(tester, firstTab());
    sessions.first.emit(editOf('lib/a.dart'));
    await settle(tester);

    // The pane beside shows the task opened first; its tool call has the file.
    await tester.tap(
      find.descendant(of: panes().last, matching: find.text('a.dart')),
    );
    await settle(tester);

    expect(panes(), findsOneWidget);
    final diff = find.byType(FileDiffView);
    expect(diff, findsOneWidget);
    expect(
      tester.getRect(diff).left,
      greaterThan(tester.getRect(panes().first).right),
      reason: 'where it was asked for',
    );
    expect(draftOf(tester, 0), isEmpty, reason: 'the task in front stays');
    // Three tabs; the change is the one beside.
    expect(
      find.descendant(
        of: find.byType(WorkbenchTabStrip),
        matching: find.byTooltip('Close'),
      ),
      findsNWidgets(3),
    );
    expect(hints(), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the plan bar gives way to two, and to a narrower window', (
    tester,
  ) async {
    await openTwo(tester);
    expect(find.byTooltip('Hide plan and details'), findsOneWidget);

    await optionClick(tester, firstTab());
    // No room for both in this width: the bar and its switch are gone.
    expect(find.byTooltip('Hide plan and details'), findsNothing);
    expect(find.byTooltip('Show plan and details'), findsNothing);
    expect(find.text(AppStrings.current.t('workspace.plan')), findsNothing);

    // Wider, the bar is back beside the two.
    tester.view.physicalSize = const Size(1540, 900);
    await settle(tester);
    expect(find.byTooltip('Hide plan and details'), findsOneWidget);
    expect(composers(), findsNWidgets(2));
    expect(
      widthOf(tester, panes().first),
      greaterThanOrEqualTo(480),
      reason: 'the bar takes its share from the room that is left',
    );
    expect(widthOf(tester, panes().last), greaterThanOrEqualTo(480));

    // Narrower than two, only the task in front is shown, as before.
    tester.view.physicalSize = const Size(1300, 800);
    await settle(tester);
    expect(composers(), findsOneWidget);
    expect(find.byTooltip('Show beside'), findsNothing);
    expect(find.byTooltip('Hide plan and details'), findsOneWidget);

    // Wide again: both are back, each where it was left.
    tester.view.physicalSize = desk;
    await settle(tester);
    expect(composers(), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('with one task there is nothing to show beside', (tester) async {
    await openWorkbench(tester, app: stepApp(), size: desk);
    await settle(tester);

    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.view_column_outlined),
          )
          .onPressed,
      isNull,
    );
    expect(hints(), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a transcript at its end stays there when the pane narrows', (
    tester,
  ) async {
    await openTwo(tester);
    talk(sessions.last);
    await settle(tester);
    final before = placeOf(tester, 0)!;
    final end = before.maxScrollExtent;
    expect(before.pixels, closeTo(end, 1));

    // The pane in front gives up half its width: still at its end.
    await optionClick(tester, firstTab());
    final after = placeOf(tester, 0)!;
    expect(after.viewportDimension, before.viewportDimension);
    expect(
      after.maxScrollExtent,
      greaterThan(end),
      reason: 'the same words wrap into more lines in a narrower pane',
    );
    expect(after.pixels, closeTo(after.maxScrollExtent, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a transcript keeps its place while another tab is in front', (
    tester,
  ) async {
    await openTwo(tester);
    final read = sessions.last;
    talk(read);
    await settle(tester);
    // The user reads partway up the transcript of the task in front.
    final transcript = find.descendant(
      of: panes().first,
      matching: find.byWidgetPredicate(
        (widget) => widget is ListView && widget.controller != null,
      ),
    );
    await tester.drag(transcript, const Offset(0, 1800));
    await tester.pumpAndSettle();
    final left = placeOf(tester, 0)!;
    expect(left.pixels, lessThan(left.maxScrollExtent - 72));

    // The other task in front, then back: where it was left.
    await press(tester, LogicalKeyboardKey.digit1);
    await settle(tester);
    expect(panes(), findsOneWidget);
    await press(tester, LogicalKeyboardKey.digit2);
    await settle(tester);
    expect(placeOf(tester, 0)!.pixels, closeTo(left.pixels, 1));

    // What arrived meanwhile is not jumped to: the user was reading.
    talk(read);
    await settle(tester);
    expect(placeOf(tester, 0)!.pixels, closeTo(left.pixels, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a transcript left at its end goes to its end in a narrower pane',
    (tester) async {
      await openTwo(tester);
      talk(sessions.last);
      await settle(tester);
      final whole = placeOf(tester, 0)!.maxScrollExtent;

      // The other task comes in front, and the one that was read goes beside
      // it, in a narrower pane than it was read in.
      await optionClick(tester, firstTab());
      await tester.tap(find.byTooltip('Swap the two panes'));
      await settle(tester);

      final beside = placeOf(tester, 1)!;
      expect(beside.pixels, closeTo(beside.maxScrollExtent, 1));
      expect(
        beside.maxScrollExtent,
        greaterThan(whole),
        reason: 'the same words wrap into more lines beside',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
