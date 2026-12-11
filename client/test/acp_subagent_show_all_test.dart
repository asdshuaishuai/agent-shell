import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// The workbench's two shells each have their own way to the subagents a
/// conversation handed work to.
void main() {
  setUp(prepareWorkbenchTest);
  tearDown(endWorkbenchTest);

  /// Opens the workbench with one session and five subagents, all running, so
  /// the tracker keeps them newest first.
  Future<void> openWithSubagents(
    WidgetTester tester, {
    required Size size,
  }) async {
    final session = FakeAgentSession();
    WorkbenchPage.debugSessionFactory = (app, target) async => session;

    await openWorkbench(tester, app: stepApp(), size: size);
    await tester.pumpAndSettle();

    for (var i = 1; i <= 5; i++) {
      session.emit(
        AcpToolCall(
          toolCallId: 'sub-$i',
          title: 'Task',
          status: 'inProgress',
          kind: 'task',
          rawInput: {'description': 'Subagent $i', 'prompt': 'Do thing $i'},
        ),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('on a phone "+N" opens the list of every subagent', (
    tester,
  ) async {
    await openWithSubagents(tester, size: const Size(390, 844));

    // The compact rail shows four.
    expect(find.text('+1'), findsOneWidget);

    await tester.tap(find.text('+1'));
    await tester.pumpAndSettle();
    expect(find.text('Subagents'), findsOneWidget);
    for (var i = 1; i <= 5; i++) {
      expect(find.text('Subagent $i'), findsOneWidget);
    }

    await tester.tap(find.text('Subagent 3'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Subagent details'), findsOneWidget);
    expect(find.textContaining('Do thing 3'), findsWidgets);
  });

  testWidgets('on a phone a subagent in the rail opens on its own', (
    tester,
  ) async {
    await openWithSubagents(tester, size: const Size(390, 844));

    // The rail's round buttons are named by tooltip; the first is the newest.
    await tester.tap(
      find.descendant(
        of: find.byTooltip('Subagent 5'),
        matching: find.byType(InkWell),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Subagent details'), findsOneWidget);
    expect(find.textContaining('Do thing 5'), findsWidgets);
  });

  testWidgets('on a desktop the subagents are in the side panel, not a rail', (
    tester,
  ) async {
    await openWithSubagents(tester, size: const Size(1440, 900));

    // Nothing floats over the transcript: the side panel lists them all.
    expect(find.text('+2'), findsNothing);
    expect(find.text('Subagent 1'), findsNothing);

    await tester.tap(find.text('Subagents'));
    await tester.pumpAndSettle();

    for (var i = 1; i <= 5; i++) {
      expect(find.text('Subagent $i'), findsOneWidget);
    }
    expect(find.textContaining('Do thing'), findsNothing);

    await tester.tap(find.text('Subagent 4'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Do thing 4'), findsWidgets);
  });

  testWidgets('a window too narrow for the side panel keeps the rail', (
    tester,
  ) async {
    await openWithSubagents(tester, size: const Size(900, 640));

    expect(find.text('+2'), findsOneWidget);
    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();

    // With no side panel to show it in, the panel under the conversation
    // opens on the subagents. The panel is short: the fourth one sits below
    // its fold, laid out but out of sight.
    expect(find.text('Subagent 2', skipOffstage: false), findsOneWidget);
    expect(
      find.textContaining('Do thing 2', skipOffstage: false),
      findsOneWidget,
      reason: 'the first subagent the rail left out is expanded',
    );
  });
}
