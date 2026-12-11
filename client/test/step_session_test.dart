import 'dart:io';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/services/step_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_step_socket.dart';

/// StepCode reports an MCP server that could not start before it answers
/// `initialize`, so those notices reach the client before the page listens.
void main() {
  const address = 'ws://127.0.0.1:8799/step';
  const missingServer = FakeStepSocket.missingServer;
  final app = MiniApp(
    id: 'step',
    name: 'StepCode',
    kind: MiniAppKind.acp,
    accentHex: '#7C3AED',
    acp: const AcpSpec(transport: AcpTransportKind.step, target: address),
  );

  late FakeStepSocket socket;
  late Map<String, String>? headers;

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    // No token of the machine running the test, and no file to read for it.
    secureStoreForTesting = MemorySecureStore();
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    socket = FakeStepSocket();
    headers = null;
    StepSession.debugSocketFactory = (url, sent) async {
      headers = sent;
      return socket;
    };
  });

  tearDown(() async {
    StepSession.debugSocketFactory = null;
    secureStoreForTesting = null;
    BridgeCredentials.debugTokenFile = null;
    await socket.close();
  });

  test(
    'a notice sent before initialize is answered waits for the listener',
    () async {
      socket.answerInitialize(notices: [missingServer]);
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);

      // Nobody listens yet, which is the state the page is in while connecting.
      final events = <AcpEvent>[];
      final subscription = session.events.listen(events.add);
      addTearDown(subscription.cancel);

      final early = session.takeEarlyEvents();
      expect(early, hasLength(1));
      expect(
        early.single,
        isA<AcpNotice>().having(
          (notice) => notice.message,
          'message',
          missingServer,
        ),
      );
      expect(session.takeEarlyEvents(), isEmpty, reason: 'taken only once');

      // Once someone listens, notices go to the listener instead.
      socket.receive({
        'protocol': 'step-agent-sdk',
        'version': 1,
        'kind': 'event',
        'id': 'evt_late',
        'method': 'user_notification',
        'payload': {'message': 'Tool limit reached', 'type': 'warning'},
      });
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(1));
      expect(
        events.single,
        isA<AcpNotice>().having(
          (notice) => notice.message,
          'message',
          'Tool limit reached',
        ),
      );
      expect(session.takeEarlyEvents(), isEmpty);
    },
  );

  test('the notices kept for the listener are bounded', () async {
    socket.answerInitialize(
      notices: [for (var i = 0; i < 40; i++) 'Notice $i'],
    );
    final session = await StepSession.connect(app);
    addTearDown(session.dispose);

    final early = session.takeEarlyEvents();
    expect(early, hasLength(20));
    expect((early.first as AcpNotice).message, 'Notice 0');
  });

  test('the bridge token is sent as a header, not in the address', () async {
    await BridgeCredentials.instance.save(
      Uri.parse(address),
      'a token that must stay out of the URL',
    );
    socket.answerInitialize();
    final session = await StepSession.connect(app);
    addTearDown(session.dispose);

    expect(headers, {
      HttpHeaders.authorizationHeader:
          'Bearer a token that must stay out of the URL',
    });
    final request = socket.sent.single;
    expect(request['method'], 'initialize');
    expect(request.toString(), isNot(contains('must stay out of the URL')));
  });

  test(
    'a frame past the limit ends the session with a visible error',
    () async {
      socket.answerInitialize();
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);

      final events = <AcpEvent>[];
      final subscription = session.events.listen(events.add);
      addTearDown(subscription.cancel);

      socket.receiveRaw('x' * (16 * 1024 * 1024 + 1));
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(1));
      expect(
        events.single,
        isA<AcpFailure>().having(
          (failure) => failure.message,
          'message',
          AppStrings.current.t('acp.errorFrameTooLarge'),
        ),
      );
      expect(session.isConnected, isFalse);
      expect(socket.closed, isTrue);
    },
  );
}
