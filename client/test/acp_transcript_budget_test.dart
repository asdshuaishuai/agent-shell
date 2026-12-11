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

/// A tool call carrying [chars] characters of output text.
AcpToolCall bigTool(int index, {int chars = 19900}) => AcpToolCall(
  toolCallId: 'tool-$index',
  title: 'Tool $index',
  status: 'completed',
  kind: 'execute',
  texts: ['x' * chars],
);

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

  /// A window tall enough for the whole transcript to be laid out, so every
  /// item can be found by its text.
  Future<FakeAgentSession> openTallPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 60000);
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
    // Settling stops once no frame is due; the scroll debounce still runs.
    await tester.pump(const Duration(seconds: 1));
    return session;
  }

  Future<void> emit(
    WidgetTester tester,
    FakeAgentSession session,
    List<AcpEvent> events,
  ) async {
    for (final event in events) {
      session.emit(event);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  }

  String notice(int count) =>
      AppStrings.current.t('acp.transcriptTrimmed', args: {'count': count});

  testWidgets('long conversations drop whole turns, oldest first', (
    tester,
  ) async {
    final session = await openTallPage(tester);
    // 251 turns of two items each, plus the "connected" line: past 500 items.
    final events = <AcpEvent>[
      for (var i = 1; i <= 251; i++) ...[
        AcpUserText('turn $i'),
        AcpNotice('note $i'),
      ],
    ];
    await emit(tester, session, events);

    // The connected line and the first turn went; the second turn starts
    // the transcript and the notice accounts for the three items.
    expect(find.text(notice(3)), findsOneWidget);
    expect(find.text('turn 1'), findsNothing);
    expect(find.text('note 1'), findsNothing);
    expect(find.text('turn 2'), findsOneWidget);
    expect(find.text('turn 251'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('heavy turns are left out once the text budget is spent', (
    tester,
  ) async {
    final session = await openTallPage(tester);
    // 21 turns of 19.9k characters, about 418k: past the 400k budget. The
    // connected line and the first turn bring it back under.
    final events = <AcpEvent>[
      for (var i = 1; i <= 21; i++) ...[AcpUserText('turn $i'), bigTool(i)],
    ];
    await emit(tester, session, events);

    expect(find.text(notice(3)), findsOneWidget);
    expect(find.text('turn 1'), findsNothing);
    expect(find.text('Tool 1'), findsNothing);
    expect(find.text('turn 2'), findsOneWidget);
    expect(find.text('Tool 21'), findsOneWidget);
  });

  testWidgets('one oversized turn is cut at its start', (tester) async {
    final session = await openTallPage(tester);
    final events = <AcpEvent>[
      AcpUserText('turn 1'),
      for (var i = 1; i <= 26; i++) bigTool(i),
    ];
    await emit(tester, session, events);

    // The connected line, the prompt and six tools went: the other 20 stay.
    expect(find.text(notice(8)), findsOneWidget);
    expect(find.text('turn 1'), findsNothing);
    expect(find.text('Tool 6'), findsNothing);
    expect(find.text('Tool 7'), findsOneWidget);
    expect(find.text('Tool 26'), findsOneWidget);
  });

  testWidgets('a request still waiting for the user is never cut', (
    tester,
  ) async {
    final session = await openTallPage(tester);
    const permission = AcpPermissionRequest(
      id: 'perm-1',
      toolName: 'Run the deployment',
      options: [
        AcpPermissionOption(
          id: 'allow',
          name: 'Allow once',
          kind: 'allow_once',
        ),
        AcpPermissionOption(id: 'reject', name: 'Reject', kind: 'reject_once'),
      ],
    );
    final events = <AcpEvent>[
      AcpUserText('turn 1'),
      permission,
      for (var i = 1; i <= 26; i++) bigTool(i),
    ];
    await emit(tester, session, events);

    expect(find.textContaining('Run the deployment'), findsOneWidget);
    // Only what sits in front of the request can go: the connected line and
    // the prompt.
    expect(find.text(notice(2)), findsOneWidget);
    expect(find.text('turn 1'), findsNothing);
    expect(find.text('Tool 1'), findsOneWidget);
  });

  testWidgets('a new turn after trimming updates the same notice', (
    tester,
  ) async {
    final session = await openTallPage(tester);
    await emit(tester, session, [
      for (var i = 1; i <= 251; i++) ...[AcpUserText('turn $i'), bigTool(i)],
    ]);
    expect(
      find.text(notice(463)),
      findsOneWidget,
      reason: 'the connected line and 231 whole turns are gone',
    );

    await emit(tester, session, [AcpUserText('turn 252'), bigTool(252)]);

    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.data?.startsWith('Earlier messages are left out') ?? false),
      ),
      findsOneWidget,
      reason: 'one notice, not one per trim',
    );
    // The new turn pushed the list past 500 items: one more turn went.
    expect(find.text(notice(463)), findsNothing);
    expect(find.text(notice(465)), findsOneWidget);
    expect(find.text('turn 252'), findsOneWidget);
  });

  group('tool details', () {
    testWidgets('a long value is cut and says so', (tester) async {
      final session = await openTallPage(tester);
      await emit(tester, session, [
        AcpUserText('turn 1'),
        AcpToolCall(
          toolCallId: 'tool-big',
          title: 'Read the bundle',
          status: 'completed',
          kind: 'read',
          rawInput: {'path': 'bundle.js', 'content': 'y' * 50000},
        ),
      ]);

      await tester.tap(find.text('Read the bundle'));
      await tester.pumpAndSettle();

      expect(
        find.text('Truncated. Only the first part is shown.'),
        findsOneWidget,
      );
      final shown = tester
          .widget<SelectableText>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is SelectableText &&
                  (widget.data?.startsWith('{') ?? false),
            ),
          )
          .data!;
      expect(shown.length, 20000);
      expect(shown, startsWith('{\n  "path": "bundle.js"'));
    });

    testWidgets('a value too big to format is not formatted', (tester) async {
      final session = await openTallPage(tester);
      await emit(tester, session, [
        AcpUserText('turn 1'),
        AcpToolCall(
          toolCallId: 'tool-huge',
          title: 'List the directory',
          status: 'completed',
          kind: 'execute',
          // 1.2M characters: past what is worth encoding for a label.
          rawInput: {
            'files': [for (var i = 0; i < 40; i++) 'f' * 30000],
          },
        ),
      ]);

      await tester.tap(find.text('List the directory'));
      await tester.pumpAndSettle();

      expect(find.text('This value is too large to display.'), findsOneWidget);
    });

    testWidgets('a small value is shown whole', (tester) async {
      final session = await openTallPage(tester);
      await emit(tester, session, [
        AcpUserText('turn 1'),
        const AcpToolCall(
          toolCallId: 'tool-small',
          title: 'Read the config',
          status: 'completed',
          kind: 'read',
          rawInput: {'path': 'pubspec.yaml'},
        ),
      ]);

      await tester.tap(find.text('Read the config'));
      await tester.pumpAndSettle();

      expect(
        find.text('Truncated. Only the first part is shown.'),
        findsNothing,
      );
      expect(find.textContaining('"path": "pubspec.yaml"'), findsWidgets);
    });
  });
}
