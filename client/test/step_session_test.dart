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
    // It connects, then asks which models the host runs on; nothing else.
    expect(socket.sent.map((frame) => frame['method']), [
      'initialize',
      'runtime.supported_models',
      'query.start',
    ]);
    expect(socket.sent.toString(), isNot(contains('must stay out of the URL')));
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

  // Settings: which model, how hard to think, what to ask about.

  /// The models of the host, as it says them to `runtime.supported_models`.
  const models = [
    {
      'id': 'teleai/xing4.1-preview',
      'provider': 'teleai',
      'model': 'xing4.1-preview',
      'displayName': 'Xing 4.1 Preview',
    },
    {'id': 'teleai/nope', 'provider': 'teleai', 'model': 'nope'},
    {'id': 'local/llama3.1:8b', 'provider': 'local', 'model': 'llama3.1:8b'},
  ];

  /// Lets what was asked for come back.
  Future<void> answered() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Iterable<Map<String, dynamic>> sent(String prefix) => socket.sent.where(
    (frame) => frame['method'].toString().startsWith(prefix),
  );

  test(
    'it asks which models the host runs on, and offers what it says',
    () async {
      socket.answerInitialize(models: models);
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);
      await answered();

      expect(sent('runtime.supported_models'), hasLength(1));
      final settings = session.settings!;
      final model = settings[AcpSettingIds.model]!;
      expect(model.options.map((option) => option.value), [
        'teleai/xing4.1-preview',
        'teleai/nope',
        'local/llama3.1:8b',
      ]);
      // Said without a name, a model is named by what it is.
      expect(model.options.map((option) => option.name), [
        'Xing 4.1 Preview',
        'teleai/nope',
        'local/llama3.1:8b',
      ]);
      expect(model.value, isNull, reason: 'no turn has run, so none is');

      final thinking = settings[AcpSettingIds.thinking]!;
      expect(thinking.value, 'default');
      expect(thinking.options.map((option) => option.value), [
        'default',
        'off',
        'minimal',
        'low',
        'medium',
        'high',
        'xhigh',
      ]);
      expect(
        settings[AcpSettingIds.permission]!.options.map(
          (option) => option.value,
        ),
        ['default', 'acceptEdits', 'plan', 'bypassPermissions', 'dontAsk'],
      );
    },
  );

  test(
    'a host that does not say which models it has still offers the rest',
    () async {
      // Asked, and never answered.
      socket.answerInitialize(models: null);
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);
      await answered();

      final settings = session.settings!;
      expect(settings[AcpSettingIds.model]!.options, isEmpty);
      expect(settings[AcpSettingIds.thinking]!.value, 'default');
      expect(settings[AcpSettingIds.permission]!.value, 'default');
    },
  );

  test('what is chosen while nothing runs goes with the next turn', () async {
    socket.answerInitialize(models: models);
    final session = await StepSession.connect(app);
    addTearDown(session.dispose);
    final events = <AcpEvent>[];
    final subscription = session.events.listen(events.add);
    addTearDown(subscription.cancel);
    await answered();

    final before = events.length;
    await session.setSetting(AcpSettingIds.model, 'local/llama3.1:8b');
    await session.setSetting(AcpSettingIds.thinking, 'high');
    await session.setSetting(AcpSettingIds.permission, 'plan');
    // Nothing runs, so the host is not asked: there is no turn to change.
    expect(sent('query.set_'), isEmpty);
    // Each choice is said at once; with nothing running there is no more.
    expect(events.skip(before).whereType<AcpSettings>(), hasLength(3));
    final model = session.settings![AcpSettingIds.model]!;
    expect(model.value, 'local/llama3.1:8b');
    expect(model.pending, isTrue);
    expect(model.changing, isFalse);
    expect(session.settings![AcpSettingIds.thinking]!.pending, isTrue);
    expect(session.settings![AcpSettingIds.permission]!.pending, isTrue);

    Map<String, dynamic>? started;
    socket.onSend = (frame) {
      if (frame['method'] != 'query.start') return;
      started = frame;
      socket.respond(frame['id'] as String, {
        'queryId': 'q_1',
        'sessionId': 's_1',
      });
    };
    await session.sendPrompt('Write hello.md');
    expect((started!['payload'] as Map)['options'], {
      'permissionMode': 'plan',
      'hasPermissionCallback': true,
      'model': 'local/llama3.1:8b',
      'maxThinkingTokens': 49999,
    });

    // What the turn starts on is what is in effect, whatever was asked for.
    socket.message('q_1', {
      'type': 'system',
      'subtype': 'init',
      'session_id': 's_1',
      'model': 'teleai/xing4.1-preview',
      'permissionMode': 'default',
    });
    await answered();
    final running = session.settings!;
    expect(running[AcpSettingIds.model]!.value, 'teleai/xing4.1-preview');
    expect(running[AcpSettingIds.permission]!.value, 'default');
    expect(running[AcpSettingIds.thinking]!.value, 'high');
    expect(running.choices.where((choice) => choice.pending), isEmpty);
  });

  test('thinking left at default sends no cap', () async {
    socket.answerInitialize();
    final session = await StepSession.connect(app);
    addTearDown(session.dispose);
    await answered();

    await session.setSetting(AcpSettingIds.thinking, 'low');
    await session.setSetting(AcpSettingIds.thinking, 'default');
    expect(session.settings![AcpSettingIds.thinking]!.pending, isFalse);

    Map<String, dynamic>? started;
    socket.onSend = (frame) {
      if (frame['method'] != 'query.start') return;
      started = frame;
      socket.respond(frame['id'] as String, {'queryId': 'q_1'});
    };
    await session.sendPrompt('Write hello.md');
    expect((started!['payload'] as Map)['options'], {
      'permissionMode': 'default',
      'hasPermissionCallback': true,
    });
  });

  test('a choice made while a turn runs is changed at once', () async {
    socket.answerInitialize(models: models);
    final session = await StepSession.connect(app);
    addTearDown(session.dispose);
    final events = <AcpEvent>[];
    final subscription = session.events.listen(events.add);
    addTearDown(subscription.cancel);
    await answered();

    // What the host ends up on when asked for another model: that one, or
    // one it falls back to.
    String? fallsBackTo;
    socket.onSend = (frame) {
      final id = frame['id'] as String;
      switch (frame['method']) {
        case 'query.start':
          socket.respond(id, {'queryId': 'q_1', 'sessionId': 's_1'});
        case 'query.set_model':
          final model = (frame['payload'] as Map)['model'] as String;
          if (model == 'teleai/nope') {
            socket.refuse(
              id,
              'MODEL_UNAVAILABLE',
              'teleai/nope is not available',
            );
          } else {
            socket.respond(id, {'ok': true, 'model': fallsBackTo ?? model});
          }
        case 'query.set_max_thinking_tokens':
          socket.respond(id, {'ok': true, 'applied': true, 'level': 'high'});
        case 'query.set_permission_mode':
          socket.respond(id, {'ok': true, 'permissionMode': 'plan'});
      }
    };
    await session.sendPrompt('Write hello.md');

    await session.setSetting(AcpSettingIds.model, 'local/llama3.1:8b');
    final asked = sent('query.set_model').single;
    expect(asked['payload'], {'model': 'local/llama3.1:8b'});
    expect(asked['sessionId'], 's_1', reason: 'a change goes to its session');
    var model = session.settings![AcpSettingIds.model]!;
    expect(model.value, 'local/llama3.1:8b');
    expect(model.pending, isFalse, reason: 'it is in effect now');
    expect(model.changing, isFalse);

    await session.setSetting(AcpSettingIds.thinking, 'high');
    expect(sent('query.set_max_thinking_tokens').single['payload'], {
      'tokens': 49999,
    });
    await session.setSetting(AcpSettingIds.permission, 'plan');
    expect(sent('query.set_permission_mode').single['payload'], {
      'mode': 'plan',
    });
    expect(session.settings![AcpSettingIds.thinking]!.value, 'high');
    expect(session.settings![AcpSettingIds.permission]!.value, 'plan');

    // What the host applied stands over what was asked for.
    fallsBackTo = 'teleai/xing4.1-preview';
    await session.setSetting(AcpSettingIds.model, 'local/llama3.1:8b');
    expect(
      session.settings![AcpSettingIds.model]!.value,
      'teleai/xing4.1-preview',
    );

    // And what it would not is put back, with its reason.
    final before = events.length;
    fallsBackTo = null;
    await expectLater(
      session.setSetting(AcpSettingIds.model, 'teleai/nope'),
      throwsA(
        isA<AcpException>().having(
          (error) => error.message,
          'message',
          'teleai/nope is not available',
        ),
      ),
    );
    model = session.settings![AcpSettingIds.model]!;
    expect(model.value, 'teleai/xing4.1-preview');
    expect(model.changing, isFalse);
    // Said as changing, and said as it was.
    expect(events.skip(before).whereType<AcpSettings>(), hasLength(2));
  });

  test(
    'a change is said to be on its way until the host has answered',
    () async {
      socket.answerInitialize(models: models);
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);
      final events = <AcpEvent>[];
      final subscription = session.events.listen(events.add);
      addTearDown(subscription.cancel);
      await answered();

      String? held;
      socket.onSend = (frame) {
        switch (frame['method']) {
          case 'query.start':
            socket.respond(frame['id'] as String, {
              'queryId': 'q_1',
              'sessionId': 's_1',
            });
          case 'query.set_model':
            held = frame['id'] as String;
        }
      };
      await session.sendPrompt('Write hello.md');

      final changing = session.setSetting(
        AcpSettingIds.model,
        'local/llama3.1:8b',
      );
      await answered();
      expect(session.settings![AcpSettingIds.model]!.changing, isTrue);

      socket.respond(held!, {'ok': true, 'model': 'local/llama3.1:8b'});
      await changing;
      expect(session.settings![AcpSettingIds.model]!.changing, isFalse);
    },
  );

  test(
    'a change that lands after the turn is over waits for the next one',
    () async {
      socket.answerInitialize(models: models);
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);
      await answered();

      final starts = <Map<String, dynamic>>[];
      socket.onSend = (frame) {
        final id = frame['id'] as String;
        switch (frame['method']) {
          case 'query.start':
            starts.add(frame);
            socket.respond(id, {'queryId': 'q_${starts.length}'});
          case 'query.set_model':
            // The host has finished the turn; the word of it is still coming.
            socket.refuse(id, 'SESSION_NOT_FOUND', 'no matching active query');
        }
      };
      await session.sendPrompt('Write hello.md');

      await session.setSetting(AcpSettingIds.model, 'local/llama3.1:8b');
      final model = session.settings![AcpSettingIds.model]!;
      expect(model.value, 'local/llama3.1:8b');
      expect(model.pending, isTrue);
      expect(model.changing, isFalse);

      await session.sendPrompt('And goodbye.md');
      expect((starts.last['payload'] as Map)['options'], {
        'permissionMode': 'default',
        'hasPermissionCallback': true,
        'model': 'local/llama3.1:8b',
      });
    },
  );

  test(
    'a choice the host does not offer is refused without being asked',
    () async {
      socket.answerInitialize(models: models);
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);
      await answered();

      final refused = throwsA(
        isA<AcpException>().having(
          (error) => error.message,
          'message',
          AppStrings.current.t('workbench.settingNotOffered'),
        ),
      );
      await expectLater(
        session.setSetting(AcpSettingIds.model, 'nope/model'),
        refused,
      );
      await expectLater(
        session.setSetting(AcpSettingIds.permission, 'yolo'),
        refused,
      );
      await expectLater(
        session.setSetting(AcpSettingIds.mode, 'plan'),
        refused,
      );
      expect(sent('query.set_'), isEmpty);
    },
  );

  // What is in effect before any turn: the host is asked without a turn.

  test(
    'it has the host say which model is in effect as soon as it connects',
    () async {
      socket
        ..announced = 'teleai/xing4.1-preview'
        ..answerInitialize();
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);
      await answered();

      final model = session.settings![AcpSettingIds.model]!;
      expect(model.value, 'teleai/xing4.1-preview');
      expect(model.pending, isFalse);
      expect(model.options, isEmpty);
    },
  );

  test(
    'the query that runs nothing ends no turn, and takes no choice',
    () async {
      socket
        ..announced = 'teleai/xing4.1-preview'
        ..answerInitialize(models: models, holdAnnouncement: true);
      final session = await StepSession.connect(app);
      addTearDown(session.dispose);
      final events = <AcpEvent>[];
      final subscription = session.events.listen(events.add);
      addTearDown(subscription.cancel);
      await answered();
      // Chosen before the host has said anything: each still goes with the next turn.
      await session.setSetting(AcpSettingIds.model, 'local/llama3.1:8b');
      await session.setSetting(AcpSettingIds.thinking, 'high');
      await session.setSetting(AcpSettingIds.permission, 'plan');

      socket.answerAnnouncement(socket.announcement!, session: 's_9');
      await answered();
      final settings = session.settings!;
      expect(settings[AcpSettingIds.model]!.value, 'local/llama3.1:8b');
      expect(settings[AcpSettingIds.model]!.pending, isTrue);
      expect(settings[AcpSettingIds.thinking]!.pending, isTrue);
      expect(settings[AcpSettingIds.permission]!.value, 'plan');
      expect(events.whereType<AcpTurnEnd>(), isEmpty);
      expect(events.whereType<AcpNotice>(), isEmpty);
      expect(events.whereType<AcpConnected>().single.sessionId, 's_9');
      expect(session.sessionId, 's_9');

      // The turn after it is a turn: it takes what was chosen, and ends as one.
      socket.onSend = (frame) {
        if (frame['method'] != 'query.start') return;
        socket.respond(frame['id'] as String, {'queryId': 'q_1'});
      };
      await session.sendPrompt('Write hello.md');
      socket.message('q_1', {
        'type': 'system',
        'subtype': 'init',
        'session_id': 's_9',
        'model': 'local/llama3.1:8b',
        'permissionMode': 'plan',
      });
      socket.message('q_1', {
        'type': 'result',
        'subtype': 'success',
        'is_error': false,
      });
      await answered();
      expect(events.whereType<AcpTurnEnd>(), hasLength(1));
      expect(
        session.settings!.choices.where((choice) => choice.pending),
        isEmpty,
      );
    },
  );

  test('a prompt waits until the host has said what is in effect', () async {
    socket.answerInitialize(holdAnnouncement: true);
    final session = await StepSession.connect(app);
    addTearDown(session.dispose);
    await answered();
    final starts = <Map<String, dynamic>>[];
    socket.onSend = (frame) {
      if (frame['method'] != 'query.start') return;
      starts.add(frame);
      socket.respond(frame['id'] as String, {'queryId': 'q_1'});
    };

    final sending = session.sendPrompt('Write hello.md');
    await answered();
    expect(starts, isEmpty, reason: 'the host serves one query at a time');

    socket.answerAnnouncement(socket.announcement!);
    await sending;
    expect(starts.single['payload'], {
      'prompt': 'Write hello.md',
      'options': {'permissionMode': 'default', 'hasPermissionCallback': true},
    });
  });
}
