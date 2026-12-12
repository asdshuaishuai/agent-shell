import 'dart:async';
import 'dart:io';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/step_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/fake_step_socket.dart';
import 'support/workbench_harness.dart';

/// StepCode connects every MCP server in its config before it answers
/// `initialize`, and reports one that cannot start while doing so.
void main() {
  const stepAddress = 'ws://127.0.0.1:8799/step';
  String hint() => AppStrings.current.t('acp.slowStart');

  setUp(prepareWorkbenchTest);

  tearDown(() {
    endWorkbenchTest();
    StepSession.debugSocketFactory = null;
  });

  MiniApp stepApp() => MiniApp(
    id: 'step',
    name: 'StepCode',
    kind: MiniAppKind.acp,
    accentHex: '#7C3AED',
    acp: const AcpSpec(transport: AcpTransportKind.step, target: stepAddress),
  );

  /// Opens the page and lets it get as far as starting the session, which is
  /// where the eight seconds begin. The spinner never settles, so no
  /// `pumpAndSettle` until the session is in.
  Future<void> openUntilStarting(
    WidgetTester tester,
    MiniApp app,
    Future<AgentSession> Function() starting,
  ) async {
    var asked = false;
    WorkbenchPage.debugSessionFactory = (app, target) {
      asked = true;
      return starting();
    };
    // A phone: the only place that says "Connecting session…" is the
    // conversation itself.
    await openWorkbench(tester, app: app, size: const Size(390, 844));
    for (var i = 0; i < 20 && !asked; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(asked, isTrue, reason: 'the session was started');
    expect(find.text(AppStrings.current.t('acp.starting')), findsOneWidget);
    expect(find.text(hint()), findsNothing);
  }

  testWidgets('a StepCode start that takes long says so after eight seconds', (
    tester,
  ) async {
    final ready = Completer<AgentSession>();
    await openUntilStarting(tester, stepApp(), () => ready.future);

    await tester.pump(const Duration(seconds: 7));
    expect(find.text(hint()), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text(hint()), findsOneWidget);

    // The session is in: the wait is over and so is the hint.
    ready.complete(FakeAgentSession());
    await tester.pumpAndSettle();
    expect(find.text(hint()), findsNothing);
    expect(find.text(AppStrings.current.t('acp.starting')), findsNothing);
    expect(find.text(AppStrings.current.t('acp.emptyTitle')), findsOneWidget);
    // The sidebar reads the agent's catalog again once a task is in.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a start that fails after the hint shows the failure instead', (
    tester,
  ) async {
    await openUntilStarting(
      tester,
      stepApp(),
      () => Future<AgentSession>.delayed(
        const Duration(seconds: 10),
        () => throw const SocketException('Connection refused'),
      ),
    );

    await tester.pump(const Duration(seconds: 9));
    expect(find.text(hint()), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    expect(find.text(hint()), findsNothing);
    expect(find.text(AppStrings.current.t('common.retry')), findsOneWidget);
  });

  testWidgets('another agent is not told about MCP servers', (tester) async {
    final ready = Completer<AgentSession>();
    await openUntilStarting(
      tester,
      MiniApp(
        id: 'claude',
        name: 'Claude Code',
        kind: MiniAppKind.acp,
        accentHex: '#7C3AED',
        acp: const AcpSpec(
          transport: AcpTransportKind.claude,
          target: 'claude',
        ),
      ),
      () => ready.future,
    );

    await tester.pump(const Duration(seconds: 30));
    expect(find.text(hint()), findsNothing);

    ready.complete(FakeAgentSession());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('what StepCode reported while starting is in the conversation', (
    tester,
  ) async {
    final socket = FakeStepSocket()..answerInitialize();
    // The real session against a stand-in host: it reports the server before
    // it answers `initialize`, which is before the page listens.
    StepSession.debugSocketFactory = (url, headers) async => socket;

    await openWorkbench(tester, app: stepApp(), size: const Size(390, 844));
    await tester.pumpAndSettle();
    // The notice scrolls the timeline, which waits a moment before it does.
    await tester.pump(const Duration(seconds: 1));

    // It connected once, and sent the agent no prompt. What it asks without
    // a turn is only what is in effect, which the host ends by itself.
    expect(
      socket.sent.where((frame) => frame['method'] == 'initialize'),
      hasLength(1),
    );
    expect(
      socket.sent.where(
        (frame) =>
            frame['method'] == 'query.start' &&
            (frame['payload'] as Map)['prompt'] != '',
      ),
      isEmpty,
    );
    expect(find.text(AppStrings.current.t('acp.starting')), findsNothing);
    expect(find.text(FakeStepSocket.missingServer), findsOneWidget);
    // A conversation that holds nothing else is still a conversation.
    expect(find.text(AppStrings.current.t('acp.emptyTitle')), findsNothing);
  });
}
