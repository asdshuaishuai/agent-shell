import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/pages/add_dialogs.dart';
import 'package:agent_shell_mvp/services/bridge_agents.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemorySecureStore secrets;
  MiniApp? added;

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    secrets = MemorySecureStore();
    secureStoreForTesting = secrets;
    added = null;
    // The dialog probes a bridge on this machine; keep that probe away from
    // the token file of whoever runs the tests.
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    addTearDown(() => BridgeCredentials.debugTokenFile = null);
  });

  tearDown(() => secureStoreForTesting = null);

  Future<void> openBridgeForm(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async => added = await showAddBridgeAgentDialog(
                  context,
                  BridgeAgent.step,
                ),
                child: const Text('Open form'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
  }

  testWidgets('a token pasted inside the address is stored, not saved', (
    tester,
  ) async {
    await openBridgeForm(tester);
    expect(find.byType(BridgeTokenField), findsOneWidget);

    await tester.enterText(
      find.byType(TextFormField).at(1),
      'wss://192.168.1.10:8790/step?token=abc',
    );
    await submit(tester);

    expect(added?.acp?.transport, AcpTransportKind.step);
    expect(added?.acp?.target, 'wss://192.168.1.10:8790/step');
    expect(await secrets.read('bridge-token:192.168.1.10:8790'), 'abc');
  });

  testWidgets('a typed token is hidden until asked for', (tester) async {
    await openBridgeForm(tester);
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'wss://192.168.1.10:8790/step',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'typed-secret');
    await tester.pump();
    EditableText edit() =>
        tester.widget<EditableText>(find.byType(EditableText).last);
    expect(edit().controller.text, 'typed-secret');
    expect(edit().obscureText, isTrue, reason: 'a token is hidden by default');

    await tester.tap(find.byTooltip('Show token'));
    await tester.pumpAndSettle();
    expect(edit().obscureText, isFalse);

    await submit(tester);
    expect(added?.acp?.target, 'wss://192.168.1.10:8790/step');
    expect(
      await secrets.read('bridge-token:192.168.1.10:8790'),
      'typed-secret',
    );
  });

  testWidgets('the token is optional', (tester) async {
    await openBridgeForm(tester);
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'wss://192.168.1.10:8790/step',
    );
    await submit(tester);

    expect(added?.acp?.target, 'wss://192.168.1.10:8790/step');
    expect(secrets.isEmpty, isTrue);
  });

  testWidgets('the token dialog offers the stored token and saves a new one', (
    tester,
  ) async {
    await secrets.write('bridge-token:192.168.1.10:8790', 'old');
    String? entered;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async => entered = await showBridgeTokenDialog(
                  context,
                  target: 'ws://192.168.1.10:8790/step',
                ),
                child: const Text('Open form'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();

    expect(find.text('192.168.1.10:8790'), findsOneWidget);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.controller.text, 'old');
    expect(field.obscureText, isTrue, reason: 'the stored token stays hidden');
    await tester.enterText(find.byType(TextFormField), 'fresh');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(entered, 'fresh');
  });
}
