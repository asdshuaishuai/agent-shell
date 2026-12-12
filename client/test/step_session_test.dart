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
    'a query says who answers for a tool, and the answer goes back',
    () async {
      socket.answerInitialize();
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);

      final events = <AcpEvent>[];
      final subscription = session.events.listen(events.add);
      addTearDown(subscription.cancel);

      Map<String, dynamic>? started;
      socket.onSend = (frame) {
        if (frame['method'] != 'query.start') return;
        started = frame;
        socket.receive({
          'protocol': 'step-agent-sdk',
          'version': 1,
          'kind': 'response',
          'id': 'res_query',
          'replyTo': frame['id'],
          'payload': {'queryId': 'q_1', 'sessionId': 's_1'},
        });
      };
      await session.sendPrompt('Write hello.md');

      // Without this the host blocks every tool that changes anything, and
      // says so instead of asking.
      final options = (started!['payload'] as Map)['options'];
      expect(options, {
        'permissionMode': 'default',
        'hasPermissionCallback': true,
      });

      // What the host asks when a tool needs an answer first.
      socket.receive({
        'protocol': 'step-agent-sdk',
        'version': 1,
        'kind': 'request',
        'id': 'perm_1',
        'sessionId': 's_1',
        'method': 'permission.request',
        'payload': {
          'toolName': 'write_file',
          'input': {'path': 'hello.md'},
          'toolUseId': 'perm_1',
          'decisionReason': 'tool execution requires approval',
          'timeoutMs': 60000,
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(1));
      expect(
        events.single,
        isA<AcpPermissionRequest>().having(
          (request) => request.toolName,
          'toolName',
          'write_file',
        ),
      );

      // The host only asks: the two answers are named in the app's language.
      String? names() => (events.last as AcpPermissionRequest).options
          .map((option) => option.name)
          .join(' / ');
      expect(names(), 'Allow / Deny');
      AppStrings.current = AppStrings.forLocale(const Locale('zh'));
      socket.receive({
        'protocol': 'step-agent-sdk',
        'version': 1,
        'kind': 'request',
        'id': 'perm_2',
        'sessionId': 's_1',
        'method': 'permission.request',
        'payload': {
          'toolName': 'write_file',
          'input': {'path': 'hello.md'},
          'toolUseId': 'perm_2',
        },
      });
      await Future<void>.delayed(Duration.zero);
      expect(names(), '允许 / 拒绝');
      AppStrings.current = AppStrings.forLocale(const Locale('en'));

      // The host lets the tool run on "allow", and on nothing else.
      await session.respondPermission('perm_1', 'allow');
      expect(socket.sent.last['replyTo'], 'perm_1');
      expect(socket.sent.last['payload'], {'behavior': 'allow'});

      await session.respondPermission('perm_1', 'deny');
      expect(socket.sent.last['payload'], {
        'behavior': 'deny',
        'message': 'Denied by the user',
      });

      await session.cancelPermission('perm_1');
      expect(socket.sent.last['payload'], {
        'behavior': 'deny',
        'message': 'Cancelled by the user',
      });
    },
  );

  test(
    'a request the host gives up on is over; an answered one is left',
    () async {
      socket.answerInitialize();
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);

      final events = <AcpEvent>[];
      final subscription = session.events.listen(events.add);
      addTearDown(subscription.cancel);

      Map<String, dynamic> ask(String id) => {
        'protocol': 'step-agent-sdk',
        'version': 1,
        'kind': 'request',
        'id': id,
        'sessionId': 's_1',
        'method': 'permission.request',
        'payload': {
          'toolName': 'write_file',
          'input': {'path': 'hello.md'},
          'toolUseId': id,
        },
      };

      void denied(String reason) => socket.receive({
        'protocol': 'step-agent-sdk',
        'version': 1,
        'kind': 'event',
        'id': 'said',
        'method': 'query.message',
        'payload': {
          'message': {
            'type': 'permission_denied',
            'session_id': 's_1',
            'tool_name': 'write_file',
            'message': reason,
          },
        },
      });

      // The user says no to the first, and is away for the second.
      socket.receive(ask('perm_1'));
      socket.receive(ask('perm_2'));
      await Future<void>.delayed(Duration.zero);
      await session.respondPermission('perm_1', 'deny');

      // The host reports both as denied. Only the one nobody answered is over
      // by the host's doing.
      denied('Denied by the user');
      denied('permission request timed out or was denied');
      await Future<void>.delayed(Duration.zero);
      expect(events.whereType<AcpPermissionClosed>().map((event) => event.id), [
        'perm_2',
      ]);
      expect(events.whereType<AcpTextChunk>().map((event) => event.text), [
        'Denied by the user',
        'permission request timed out or was denied',
      ]);
    },
  );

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
