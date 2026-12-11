import 'dart:io';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/pages/acp_mini_app_page.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';

void main() {
  testWidgets('a token the bridge refuses can be updated in place', (
    tester,
  ) async {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    final secrets = MemorySecureStore();
    secureStoreForTesting = secrets;
    addTearDown(() => secureStoreForTesting = null);
    // The page would otherwise read the token file of the machine running it.
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    addTearDown(() => BridgeCredentials.debugTokenFile = null);

    var attempts = 0;
    AcpMiniAppPage.debugSessionFactory = (app, target) async {
      attempts += 1;
      if (attempts == 1) {
        throw const WebSocketException(
          "Connection to 'http://127.0.0.1:8799/step' was not upgraded to "
          'websocket, HTTP status code: 401',
        );
      }
      return FakeAgentSession();
    };
    addTearDown(() => AcpMiniAppPage.debugSessionFactory = null);

    const address = 'ws://127.0.0.1:8799/step';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: AcpMiniAppPage(
          app: MiniApp(
            id: 'step',
            name: 'StepCode',
            kind: MiniAppKind.acp,
            accentHex: '#7C3AED',
            acp: AcpSpec(transport: AcpTransportKind.step, target: address),
          ),
        ),
      ),
    );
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
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    secureStoreForTesting = MemorySecureStore();
    addTearDown(() => secureStoreForTesting = null);
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    addTearDown(() => BridgeCredentials.debugTokenFile = null);
    AcpMiniAppPage.debugSessionFactory = (app, target) async {
      throw const SocketException('Connection refused');
    };
    addTearDown(() => AcpMiniAppPage.debugSessionFactory = null);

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

    expect(find.text('Update token'), findsNothing);
    expect(find.text(AppStrings.current.t('common.retry')), findsOneWidget);
  });
}
