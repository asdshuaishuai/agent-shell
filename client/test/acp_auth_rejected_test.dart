import 'dart:io';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

void main() {
  setUp(prepareWorkbenchTest);
  tearDown(endWorkbenchTest);

  testWidgets('a token the bridge refuses can be updated in place', (
    tester,
  ) async {
    final secrets = MemorySecureStore();
    secureStoreForTesting = secrets;

    var attempts = 0;
    WorkbenchPage.debugSessionFactory = (app, target) async {
      attempts += 1;
      if (attempts == 1) {
        throw const WebSocketException(
          "Connection to 'http://127.0.0.1:8799/step' was not upgraded to "
          'websocket, HTTP status code: 401',
        );
      }
      return FakeAgentSession();
    };

    await openWorkbench(tester, app: stepApp());
    await tester.pumpAndSettle();

    // The failure names the token, not the transport, and offers the fix.
    expect(
      find.text(AppStrings.current.t('acp.errorBridgeToken')),
      findsOneWidget,
    );
    expect(find.text('Update token'), findsOneWidget);

    await tester.tap(find.text('Update token'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'fresh');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(
      await secrets.read('bridge-token:127.0.0.1:8799'),
      'fresh',
      reason: 'the new token is kept, not put in the saved address',
    );
    expect(attempts, 2, reason: 'saving reconnects with the new token');
    expect(find.text('Update token'), findsNothing);
    expect(
      find.text(AppStrings.current.t('acp.errorBridgeToken')),
      findsNothing,
    );
  });

  testWidgets('an unreachable bridge keeps the plain retry', (tester) async {
    WorkbenchPage.debugSessionFactory = (app, target) async {
      throw const SocketException('Connection refused');
    };

    await openWorkbench(tester, app: stepApp());
    await tester.pumpAndSettle();

    expect(find.text('Update token'), findsNothing);
    expect(find.text(AppStrings.current.t('common.retry')), findsOneWidget);
  });

  testWidgets('retry starts the task over where it was', (tester) async {
    var attempts = 0;
    final session = FakeAgentSession();
    WorkbenchPage.debugSessionFactory = (app, target) async {
      attempts += 1;
      if (attempts == 1) throw const SocketException('Connection refused');
      return session;
    };
    // A mini app that already points at one workspace and one task: retrying
    // goes back to exactly that.
    final app = const MiniApp(
      id: 'step',
      name: 'StepCode',
      kind: MiniAppKind.acp,
      accentHex: '#7C3AED',
      acp: AcpSpec(
        transport: AcpTransportKind.step,
        target: 'ws://127.0.0.1:8799/step?cwd=%2Fw&session=s-1',
      ),
    );

    await openWorkbench(tester, app: app);
    await tester.pumpAndSettle();
    await tester.tap(find.text(AppStrings.current.t('common.retry')));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text(AppStrings.current.t('common.retry')), findsNothing);
    expect(find.text(AppStrings.current.t('acp.emptyTitle')), findsOneWidget);
    // The sidebar reads the agent's catalog again once a task is in.
    await tester.pump(const Duration(seconds: 1));
  });
}
