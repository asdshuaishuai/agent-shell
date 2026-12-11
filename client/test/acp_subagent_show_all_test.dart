import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/pages/acp_mini_app_page.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';

void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    secureStoreForTesting = MemorySecureStore();
    // The page would otherwise read the token file of the machine running it.
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
  });

  tearDown(() {
    secureStoreForTesting = null;
    BridgeCredentials.debugTokenFile = null;
    AcpMiniAppPage.debugSessionFactory = null;
  });

  Future<FakeAgentSession> openAgentPage(
    WidgetTester tester, {
    required Size size,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = FakeAgentSession();
    AcpMiniAppPage.debugSessionFactory = (app, target) async => session;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: AcpMiniAppPage(
          app: MiniApp(
            id: 'step',
            name: 'StepCode',
            kind: MiniAppKind.acp,
            accentHex: '#7C3AED',
            acp: const AcpSpec(
              transport: AcpTransportKind.step,
              target: 'ws://127.0.0.1:8799/step',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // All running, so the tracker keeps them newest first.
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
    return session;
  }

  testWidgets('"+N" focuses the next subagent in the workspace pane', (
    tester,
  ) async {
    await openAgentPage(tester, size: const Size(1440, 900));

    // The wide rail shows three; the other two are named in the pane.
    expect(find.text('+2'), findsOneWidget);
    expect(find.textContaining('Do thing'), findsNothing);

    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();

    expect(find.text('Subagent 2'), findsOneWidget);
    expect(
      find.textContaining('Do thing 2'),
      findsOneWidget,
      reason: 'the first subagent the rail left out is expanded',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('"+N" on a phone opens the list of every subagent', (
    tester,
  ) async {
    await openAgentPage(tester, size: const Size(390, 844));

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
}
