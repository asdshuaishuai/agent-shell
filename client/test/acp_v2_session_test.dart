import 'dart:async';
import 'dart:convert';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/acp_session_factory.dart';
import 'package:agent_shell_mvp/services/acp_v2_events.dart';
import 'package:agent_shell_mvp/services/acp_v2_session.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_acp_agent.dart';
import 'support/fake_acp_v2_agent.dart';

Future<void> delivered() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final app = MiniApp(
    id: 'agent',
    name: 'Agent',
    kind: MiniAppKind.acp,
    accentHex: '#7C3AED',
    acp: const AcpSpec(
      transport: AcpTransportKind.websocket,
      target: 'ws://127.0.0.1:8799/agent',
      cwd: '/work/project',
    ),
  );

  FakeAcpV2Agent? agent;
  AcpV2Session? session;
  late List<AcpEvent> events;
  StreamSubscription<AcpEvent>? subscription;
  late FakeAcpV2Agent peer;
  late AcpV2Session v2;

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    secureStoreForTesting = MemorySecureStore();
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
  });

  tearDown(() async {
    await subscription?.cancel();
    subscription = null;
    await session?.dispose();
    await agent?.close();
    secureStoreForTesting = null;
    BridgeCredentials.debugTokenFile = null;
  });

  Future<void> connect({String? target, bool replayHistory = true}) async {
    final (made, stream) = FakeAcpV2Agent.pair();
    agent = made;
    session = (await AcpV2Session.tryConnect(
      app.acp!,
      target: target,
      replayHistory: replayHistory,
      debugStreamFactory: (spec, target) => stream,
    ))!;
    peer = agent!;
    v2 = session!;
    events = [...v2.takeEarlyEvents()];
    subscription = v2.events.listen(events.add);
  }

  test('negotiates v2 and opens a new session', () async {
    await connect();

    expect(v2.protocolVersion, 2);
    expect(v2.sessionId, 'v2-session');
    expect(peer.calls.map((call) => call.method), [
      'initialize',
      'session/new',
    ]);
    expect(peer.calls.first.params['protocolVersion'], 2);
    expect(peer.calls.first.params['info'], {
      'name': 'agent-shell',
      'title': 'Agent Shell',
      'version': '1.0.0',
    });
    expect(peer.calls.last.params, {
      'cwd': '/work/project',
      'mcpServers': <Object>[],
    });
    expect(events.whereType<AcpConnected>().single.sessionId, 'v2-session');
  });

  test('prompt ACK is not completion; idle ends the turn once', () async {
    await connect();

    await v2.sendPrompt('hello');
    await delivered();
    expect(peer.calls.last.method, 'session/prompt');
    expect(peer.calls.last.params['prompt'], [
      {'type': 'text', 'text': 'hello'},
    ]);
    expect(peer.calls.last.params['idempotencyKey'], isNotEmpty);
    expect(events.whereType<AcpPromptAccepted>().single.messageId, 'msg-1');
    expect(events.whereType<AcpTurnEnd>(), isEmpty);

    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'state_update',
      'state': 'running',
    });
    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'agent_message_chunk',
      'messageId': 'msg-1',
      'content': {'type': 'text', 'text': 'Hello'},
    });
    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'state_update',
      'state': 'idle',
      'stopReason': 'end_turn',
    });
    await delivered();

    expect(events.whereType<AcpStateUpdate>().map((event) => event.state), [
      'running',
      'idle',
    ]);
    expect(events.whereType<AcpMessageChunk>().single.content, {
      'type': 'text',
      'text': 'Hello',
    });
    expect(events.whereType<AcpTurnEnd>(), hasLength(1));

    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'state_update',
      'state': 'idle',
      'stopReason': 'end_turn',
    });
    await delivered();
    expect(events.whereType<AcpTurnEnd>(), hasLength(1));
  });

  test('message upserts preserve omitted and cleared content', () async {
    await connect();

    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'agent_message',
      'messageId': 'msg-1',
      'content': [
        {'type': 'text', 'text': 'A'},
      ],
    });
    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'agent_message_chunk',
      'messageId': 'msg-1',
      'content': {'type': 'text', 'text': 'B'},
    });
    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'agent_message',
      'messageId': 'msg-1',
    });
    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'agent_message',
      'messageId': 'msg-1',
      'content': null,
    });
    await peer.sendUpdate('v2-session', {
      'sessionUpdate': 'agent_message',
      'messageId': 'msg-1',
      'content': <Object>[],
    });
    await delivered();

    final upserts = events.whereType<AcpMessageUpsert>().toList();
    expect(upserts, hasLength(4));
    expect(upserts[0].contentProvided, isTrue);
    expect(upserts[0].content.single['text'], 'A');
    expect(upserts[1].contentProvided, isFalse);
    expect(upserts[1].content, isEmpty);
    expect(upserts[2].contentProvided, isTrue);
    expect(upserts[2].content, isEmpty);
    expect(upserts[3].contentProvided, isTrue);
    expect(upserts[3].content, isEmpty);
    expect(events.whereType<AcpMessageChunk>().single.content['text'], 'B');
  });

  test(
    'an agent selecting v1 is reopened through the typed v1 client',
    () async {
      final (probe, probeStream) = FakeAcpV2Agent.pair();
      probe.negotiatedVersion = 1;
      agent = probe;
      final (v1Agent, v1Stream) = FakeAcpAgent.pair();
      var opens = 0;
      addTearDown(() async {
        await v1Agent.close();
      });

      final connected = await connectAcpSessionAuto(
        app,
        debugStreamFactory: (spec, target) {
          opens++;
          return opens == 1 ? probeStream : v1Stream;
        },
      );
      addTearDown(connected.dispose);

      expect(connected, isA<AcpSession>());
      expect(connected.protocolVersion, 1);
      expect(connected.sessionId, 'fake-session');
      expect(opens, 2);
      expect(probe.calls.map((call) => call.method), ['initialize']);
      expect(probe.calls.single.params['protocolVersion'], 2);
    },
  );

  test('a rejected v2 initialize shape falls back to typed v1', () async {
    final (probe, probeStream) = FakeAcpV2Agent.pair();
    probe.initializeFailure = StateError('v2 initialize rejected');
    agent = probe;
    final (v1Agent, v1Stream) = FakeAcpAgent.pair();
    addTearDown(() async {
      await v1Agent.close();
    });
    var opens = 0;

    final connected = await connectAcpSessionAuto(
      app,
      debugStreamFactory: (spec, target) {
        opens++;
        return opens == 1 ? probeStream : v1Stream;
      },
    );
    addTearDown(connected.dispose);

    expect(connected, isA<AcpSession>());
    expect(connected.protocolVersion, 1);
    expect(opens, 2);
    expect(probe.calls.map((call) => call.method), ['initialize']);
  });

  test('unsupported negotiated major versions fail explicitly', () async {
    final (probe, stream) = FakeAcpV2Agent.pair();
    probe.negotiatedVersion = 3;
    agent = probe;

    await expectLater(
      AcpV2Session.tryConnect(
        app.acp!,
        debugStreamFactory: (spec, target) => stream,
      ),
      throwsA(isA<AcpException>()),
    );
    expect(probe.calls.single.method, 'initialize');
  });

  test('resume requests full replay and buffers replay completion', () async {
    final (made, stream) = FakeAcpV2Agent.pair();
    agent = made;
    made.beforeResumeReply = () async {
      await made.sendUpdate('old-session', {
        'sessionUpdate': 'user_message',
        'messageId': 'u1',
        'content': [
          {'type': 'text', 'text': 'old prompt'},
        ],
      });
      await made.sendUpdate('old-session', {
        'sessionUpdate': 'replay_complete',
      });
      await made.sendUpdate('old-session', {
        'sessionUpdate': 'state_update',
        'state': 'idle',
      });
    };
    session = await AcpV2Session.tryConnect(
      app.acp!,
      target:
          'ws://127.0.0.1:8799/agent?cwd=%2Fwork%2Fproject&session=old-session',
      debugStreamFactory: (spec, target) => stream,
    );
    peer = made;
    v2 = session!;
    events = [...v2.takeEarlyEvents()];
    subscription = v2.events.listen(events.add);

    expect(peer.calls.map((call) => call.method), [
      'initialize',
      'session/resume',
    ]);
    expect(peer.calls.last.params['sessionId'], 'old-session');
    expect(peer.calls.last.params['replayFrom'], {'type': 'start'});
    expect(
      events.whereType<AcpMessageUpsert>().single.content.single['text'],
      'old prompt',
    );
    expect(
      events.whereType<AcpReplayComplete>().single.sessionId,
      'old-session',
    );
    expect(events.whereType<AcpTurnEnd>(), isEmpty);
  });

  test(
    'cancel is a notification and idle cancelled confirms completion',
    () async {
      await connect();
      await v2.sendPrompt('hello');
      await delivered();
      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'state_update',
        'state': 'running',
      });

      await v2.cancel();
      await delivered();
      expect(peer.notifications.last, {
        'method': 'session/cancel',
        'params': {'sessionId': 'v2-session'},
      });
      expect(events.whereType<AcpTurnEnd>(), isEmpty);

      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'state_update',
        'state': 'idle',
        'stopReason': 'cancelled',
      });
      await delivered();
      expect(events.whereType<AcpTurnEnd>(), hasLength(1));
    },
  );

  test('permission requests return the selected outcome', () async {
    await connect();
    final response = peer.requestPermission({
      'sessionId': 'v2-session',
      'title': 'Run tests?',
      'description': 'Runs the suite',
      'subject': {
        'type': 'command',
        'command': 'flutter test',
        'cwd': '/work/project',
      },
      'options': [
        {'optionId': 'allow', 'name': 'Allow', 'kind': 'allow_once'},
      ],
    });
    await delivered();

    final request = events.whereType<AcpV2PermissionRequest>().single;
    expect(request.title, 'Run tests?');
    expect(request.description, 'Runs the suite');
    expect(request.subject?['command'], 'flutter test');
    await v2.respondPermission(request.id, 'allow');
    expect(await response, {
      'outcome': {'outcome': 'selected', 'optionId': 'allow'},
    });
  });

  test(
    'a tool-call permission subject updates the tool before prompting',
    () async {
      await connect();
      final response = peer.requestPermission({
        'sessionId': 'v2-session',
        'title': 'Run tests?',
        'subject': {
          'type': 'tool_call',
          'toolCall': {
            'toolCallId': 'call-1',
            'title': 'Run tests',
            'status': 'in_progress',
            'rawInput': {'command': 'flutter test'},
          },
        },
        'options': [
          {'optionId': 'allow', 'name': 'Allow', 'kind': 'allow_once'},
        ],
      });
      await delivered();

      final tool = events.whereType<AcpToolCallUpsert>().single;
      expect(tool.toolCallId, 'call-1');
      expect(tool.title, 'Run tests');
      expect(tool.status, 'in_progress');
      final request = events.whereType<AcpV2PermissionRequest>().single;
      expect(request.subject?['type'], 'tool_call');
      await v2.respondPermission(request.id, 'allow');
      expect(await response, {
        'outcome': {'outcome': 'selected', 'optionId': 'allow'},
      });
    },
  );

  test(
    'tool, terminal, plan and subagent updates retain v2 semantics',
    () async {
      await connect();
      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'tool_call_update',
        'toolCallId': 'call-1',
        'title': 'Run command',
        'kind': 'execute',
        'status': 'in_progress',
        'content': [
          {
            'type': 'diff',
            'changes': [
              {'operation': 'modify', 'path': '/work/project/a.dart'},
            ],
          },
        ],
      });
      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'tool_call_content_chunk',
        'toolCallId': 'call-1',
        'content': {
          'type': 'content',
          'content': {'type': 'text', 'text': 'working'},
        },
      });
      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'terminal_update',
        'terminalId': 'term-1',
        'command': 'flutter test',
        'cwd': '/work/project',
        'output': {'data': base64Encode(utf8.encode('snapshot'))},
      });
      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'terminal_output_chunk',
        'terminalId': 'term-1',
        'data': base64Encode(utf8.encode(' chunk')),
      });
      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'plan_update',
        'plan': {
          'type': 'items',
          'planId': 'plan-1',
          'entries': [
            {'content': 'Test', 'priority': 'high', 'status': 'in_progress'},
          ],
        },
      });
      await peer.sendUpdate('v2-session', {
        'sessionUpdate': 'subagent_update',
        'sessionId': 'child-1',
        'title': 'Investigator',
        'capabilities': {'cancel': <Object>{}},
        'state': {'state': 'running'},
      });
      await delivered();

      final tool = events.whereType<AcpToolCallUpsert>().single;
      expect(tool.contentProvided, isTrue);
      expect(tool.content!.single['type'], 'diff');
      expect(
        events.whereType<AcpToolCallContentChunk>().single.content['content'],
        {'type': 'text', 'text': 'working'},
      );
      final terminal = events.whereType<AcpTerminalUpdate>().single;
      expect(terminal.outputProvided, isTrue);
      expect(utf8.decode(terminal.output!), 'snapshot');
      expect(
        utf8.decode(events.whereType<AcpTerminalOutputChunk>().single.data),
        ' chunk',
      );
      final plan = events.whereType<AcpPlanUpdate>().single;
      expect(plan.planId, 'plan-1');
      expect(plan.entries!.single.content, 'Test');
      final subagent = events.whereType<AcpSubagentUpdate>().single;
      expect(subagent.parentSessionId, 'v2-session');
      expect(subagent.childSessionId, 'child-1');
      expect(subagent.capabilities, {'cancel': <Object>{}});
    },
  );

  test('list, auth, settings and close use v2 method shapes', () async {
    final (made, stream) = FakeAcpV2Agent.pair();
    made.initializeExtra = {
      'capabilities': {
        'session': <String, dynamic>{},
        'auth': {'status': <String, dynamic>{}},
      },
      'authMethods': [
        {'methodId': 'agent-login', 'name': 'Login', 'type': 'agent'},
      ],
    };
    made.opening = {
      'sessionId': 'v2-session',
      'configOptions': [
        {
          'configId': 'model',
          'name': 'Model',
          'type': 'select',
          'currentValue': 'one',
          'options': [
            {'value': 'one', 'name': 'One'},
            {'value': 'two', 'name': 'Two'},
          ],
        },
      ],
    };
    made.listResponse = {
      'sessions': [
        {'sessionId': 's1', 'cwd': '/work/project', 'title': 'One'},
      ],
      'nextCursor': 'next',
    };
    made.authStatusResponse = {'state': 'authenticated'};
    agent = made;
    session = await AcpV2Session.tryConnect(
      app.acp!,
      debugStreamFactory: (spec, target) => stream,
    );
    peer = made;
    v2 = session!;
    events = [...v2.takeEarlyEvents()];
    subscription = v2.events.listen(events.add);

    final listed = await v2.listSessions(cwd: '/work/project');
    expect(listed.sessions.single.title, 'One');
    expect(listed.nextCursor, 'next');
    await v2.authenticate('agent-login');
    expect(await v2.authStatus(), {'state': 'authenticated'});
    await v2.logout();
    await v2.setSetting('model', 'two');
    expect(v2.settings!['model']!.value, 'two');
    expect(
      peer.calls
          .where((call) => call.method == 'session/set_config_option')
          .single
          .params,
      {
        'sessionId': 'v2-session',
        'configId': 'model',
        'type': 'id',
        'value': 'two',
      },
    );

    await v2.closeSession();
    await delivered();
    expect(peer.calls.last.method, 'session/close');
    expect(v2.sessionId, isNull);
    expect(events.whereType<AcpDisconnected>(), hasLength(1));
  });
}
