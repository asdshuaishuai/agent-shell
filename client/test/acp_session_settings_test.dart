import 'dart:async';

import 'package:acp_dart/acp_dart.dart';
import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_acp_agent.dart';

/// Lets what was asked for come back.
Future<void> answered() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// What an agent says its session may be set to when every kind is on offer.
NewSessionResponse fullSession() => NewSessionResponse(
  sessionId: 's-1',
  models: SessionModelState(
    availableModels: [
      ModelInfo(modelId: 'sonnet', name: 'Sonnet', description: 'Quick'),
      ModelInfo(modelId: 'opus', name: 'Opus'),
    ],
    currentModelId: 'opus',
  ),
  modes: SessionModeState(
    availableModes: [
      SessionMode(id: 'build', name: 'Build'),
      SessionMode(id: 'plan', name: 'Plan', description: 'Reads, never writes'),
    ],
    currentModeId: 'build',
  ),
  configOptions: [
    SessionConfigOption(
      id: 'effort',
      name: 'Effort',
      description: 'How hard it thinks',
      currentValue: 'high',
      options: UngroupedSessionConfigSelectOptions(
        options: [
          SessionConfigSelectOption(value: 'low', name: 'Low'),
          SessionConfigSelectOption(
            value: 'high',
            name: 'High',
            description: 'Slower, and better',
          ),
        ],
      ),
    ),
    SessionConfigOption(
      id: 'sandbox',
      name: 'Sandbox',
      type: 'boolean',
      currentValue: true,
    ),
    SessionConfigOption(
      id: 'team',
      name: 'Team',
      currentValue: 'b',
      options: GroupedSessionConfigSelectOptions(
        groups: [
          SessionConfigSelectGroup(
            group: 'first',
            name: 'First',
            options: [SessionConfigSelectOption(value: 'a', name: 'A')],
          ),
          SessionConfigSelectGroup(
            group: 'second',
            name: 'Second',
            options: [SessionConfigSelectOption(value: 'b', name: 'B')],
          ),
        ],
      ),
    ),
    // Said once: the agent's own lists stand over a choice of the same among
    // its options. Claude Code tells of its mode both ways.
    SessionConfigOption(
      id: 'model',
      name: 'Model',
      currentValue: 'other',
      options: UngroupedSessionConfigSelectOptions(
        options: [SessionConfigSelectOption(value: 'other', name: 'Other')],
      ),
    ),
    SessionConfigOption(
      id: 'mode',
      name: 'Mode',
      currentValue: 'plan',
      options: UngroupedSessionConfigSelectOptions(
        options: [SessionConfigSelectOption(value: 'plan', name: 'Plan')],
      ),
    ),
  ],
);

/// What dsh says: its models are a choice among its options, in two groups,
/// by the route they go.
NewSessionResponse dshSession() => NewSessionResponse(
  sessionId: 's-1',
  configOptions: [
    SessionConfigOption(
      id: 'model',
      name: 'Model',
      currentValue: '["deepseek-official","deepseek-v4-flash"]',
      options: GroupedSessionConfigSelectOptions(
        groups: [
          SessionConfigSelectGroup(
            group: 'deepseek-official',
            name: 'DeepSeek',
            options: [
              SessionConfigSelectOption(
                value: '["deepseek-official","deepseek-v4-flash"]',
                name: 'deepseek-v4-flash',
              ),
            ],
          ),
          SessionConfigSelectGroup(
            group: 'deepseek-account',
            name: 'DeepSeek Account',
            options: [
              SessionConfigSelectOption(
                value: '["deepseek-account","deepseek-flash"]',
                name: 'DeepSeek-V4.1-Flash',
              ),
              SessionConfigSelectOption(
                value: '["deepseek-account","deepseek-v4-pro"]',
                name: 'DeepSeek-V4-Pro',
              ),
            ],
          ),
        ],
      ),
    ),
    SessionConfigOption(
      id: 'reasoning_effort',
      name: 'Reasoning effort',
      currentValue: 'high',
      options: UngroupedSessionConfigSelectOptions(
        options: [
          SessionConfigSelectOption(value: 'low', name: 'Low'),
          SessionConfigSelectOption(value: 'high', name: 'High'),
        ],
      ),
    ),
  ],
);

void main() {
  final app = MiniApp(
    id: 'claude',
    name: 'Claude Code',
    kind: MiniAppKind.acp,
    accentHex: '#D97757',
    acp: const AcpSpec(
      transport: AcpTransportKind.websocket,
      target: 'ws://127.0.0.1:8799/claude',
    ),
  );

  /// What the agent says its session may be set to.
  late NewSessionResponse opening;
  late Future<void> Function()? beforeNewSessionReply;
  late FakeAcpAgent agent;
  late AcpSession session;
  late List<AcpEvent> events;

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    secureStoreForTesting = MemorySecureStore();
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    opening = NewSessionResponse(sessionId: 's-1');
    beforeNewSessionReply = null;
    AcpSession.debugStreamFactory = (spec, target) {
      final (made, stream) = FakeAcpAgent.pair();
      made.opening = opening;
      made.beforeNewSessionReply = () async => beforeNewSessionReply?.call();
      agent = made;
      return stream;
    };
  });

  tearDown(() async {
    AcpSession.debugStreamFactory = null;
    secureStoreForTesting = null;
    BridgeCredentials.debugTokenFile = null;
    await session.dispose();
    await agent.close();
  });

  /// Connects to the agent, listening from the start.
  Future<void> connect() async {
    session = await AcpSession.connect(app);
    events = [];
    session.events.listen(events.add);
  }

  test('an existing session target stays on the bridge resume path', () async {
    const resumeApp = MiniApp(
      id: 'claude',
      name: 'Claude Code',
      kind: MiniAppKind.acp,
      accentHex: '#D97757',
      acp: AcpSpec(
        transport: AcpTransportKind.claude,
        target: 'ws://127.0.0.1:8799/claude?cwd=%2Fw&session=s-1',
      ),
    );
    AcpSpec? seen;
    AcpSession.debugStreamFactory = (spec, target) {
      seen = spec;
      final (made, stream) = FakeAcpAgent.pair();
      agent = made;
      return stream;
    };

    session = await AcpSession.connect(resumeApp, preferLocal: true);

    expect(seen?.transport, AcpTransportKind.claude);
    expect(seen?.target, contains('session=s-1'));
  });

  test(
    'history replayed while opening is buffered for the first subscriber',
    () async {
      beforeNewSessionReply = () async {
        await agent.connection.sessionUpdate(
          SessionNotification(
            sessionId: 's-1',
            update: UserMessageChunkSessionUpdate(
              content: TextContentBlock(type: 'text', text: 'old prompt'),
            ),
          ),
        );
        await agent.connection.sessionUpdate(
          SessionNotification(
            sessionId: 's-1',
            update: AgentMessageChunkSessionUpdate(
              content: TextContentBlock(type: 'text', text: 'old reply'),
            ),
          ),
        );
      };

      session = await AcpSession.connect(app);
      final early = session.takeEarlyEvents();

      expect(early.whereType<AcpUserText>().single.text, 'old prompt');
      expect(early.whereType<AcpTextChunk>().single.text, 'old reply');
      expect(session.takeEarlyEvents(), isEmpty);
    },
  );

  test(
    'what the agent says its session may be set to is what is offered',
    () async {
      opening = fullSession();
      await connect();

      final settings = session.settings!;
      expect(settings.choices.map((choice) => choice.id), [
        'model',
        'mode',
        'effort',
        'sandbox',
        'team',
      ]);
      final model = settings[AcpSettingIds.model]!;
      expect(model.value, 'opus');
      expect(model.options.map((option) => option.name), ['Sonnet', 'Opus']);
      expect(model.options.first.description, 'Quick');
      expect(settings[AcpSettingIds.mode]!.value, 'build');
      expect(
        settings[AcpSettingIds.mode]!.options.last.description,
        'Reads, never writes',
      );

      final effort = settings['effort']!;
      expect(effort.name, 'Effort');
      expect(effort.description, 'How hard it thinks');
      expect(effort.options.last.description, 'Slower, and better');
      final sandbox = settings['sandbox']!;
      expect(sandbox.value, 'true');
      expect(sandbox.options.map((option) => option.name), ['On', 'Off']);
      expect(settings['team']!.options.map((option) => option.group), [
        'First',
        'Second',
      ]);
    },
  );

  test('a session the agent says nothing about offers nothing', () async {
    await connect();
    expect(session.settings!.choices, isEmpty);
    await expectLater(
      session.setSetting(AcpSettingIds.model, 'opus'),
      throwsA(isA<AcpException>()),
    );
    expect(agent.calls, isEmpty);
  });

  test('a change goes the way the agent takes it', () async {
    opening = fullSession();
    await connect();

    await session.setSetting(AcpSettingIds.model, 'sonnet');
    expect(agent.calls.last.method, 'session/set_model');
    expect(agent.calls.last.params, {'sessionId': 's-1', 'modelId': 'sonnet'});
    expect(session.settings![AcpSettingIds.model]!.value, 'sonnet');

    await session.setSetting(AcpSettingIds.mode, 'plan');
    expect(agent.calls.last.method, 'session/set_mode');
    expect(agent.calls.last.params, {'sessionId': 's-1', 'modeId': 'plan'});

    await session.setSetting('effort', 'low');
    expect(agent.calls.last.method, 'session/set_config_option');
    expect(agent.calls.last.params, {
      'sessionId': 's-1',
      'configId': 'effort',
      'value': 'low',
    });

    // A yes-and-no option is asked in its own terms.
    await session.setSetting('sandbox', 'false');
    expect(agent.calls.last.params, {
      'sessionId': 's-1',
      'configId': 'sandbox',
      'value': false,
      'type': 'boolean',
    });
    expect(session.settings!['sandbox']!.value, 'false');
    expect(session.settings!['effort']!.value, 'low');
    expect(agent.calls, hasLength(4));
  });

  test(
    'a change is said to be on its way until the agent has answered',
    () async {
      opening = fullSession();
      await connect();
      agent.hold['session/set_model'] = Completer<void>();

      final changing = session.setSetting(AcpSettingIds.model, 'sonnet');
      await answered();
      expect(session.settings![AcpSettingIds.model]!.changing, isTrue);

      agent.hold['session/set_model']!.complete();
      await changing;
      expect(session.settings![AcpSettingIds.model]!.changing, isFalse);
    },
  );

  test('what the agent will not do is not done, and says why', () async {
    opening = fullSession();
    await connect();
    agent.refuse['session/set_model'] = RequestError(-32000, 'No such model');

    await expectLater(
      session.setSetting(AcpSettingIds.model, 'sonnet'),
      throwsA(
        isA<AcpException>().having(
          (error) => error.message,
          'message',
          'No such model',
        ),
      ),
    );
    final model = session.settings![AcpSettingIds.model]!;
    expect(model.value, 'opus');
    expect(model.changing, isFalse);
  });

  test(
    'a choice the agent does not offer is refused without being asked',
    () async {
      opening = fullSession();
      await connect();

      final refused = throwsA(
        isA<AcpException>().having(
          (error) => error.message,
          'message',
          AppStrings.current.t('workbench.settingNotOffered'),
        ),
      );
      await expectLater(
        session.setSetting(AcpSettingIds.model, 'nope'),
        refused,
      );
      await expectLater(session.setSetting('effort', 'max'), refused);
      await expectLater(session.setSetting('never-heard-of', 'x'), refused);
      expect(agent.calls, isEmpty);
    },
  );

  test(
    'the account model preferred at the start is the one shown, and chosen by',
    () async {
      opening = dshSession();
      session = await AcpSession.connect(
        MiniApp(
          id: 'dsh',
          name: 'dsh',
          kind: MiniAppKind.acp,
          accentHex: '#0F766E',
          acp: const AcpSpec(
            transport: AcpTransportKind.dsh,
            target: 'ws://127.0.0.1:8799/dsh',
          ),
        ),
      );

      expect(agent.calls.map((call) => call.method), [
        'session/set_config_option',
      ]);
      final model = session.settings![AcpSettingIds.model]!;
      expect(model.value, '["deepseek-account","deepseek-flash"]');
      expect(model.options.map((option) => option.group), [
        'DeepSeek',
        'DeepSeek Account',
        'DeepSeek Account',
      ]);
      expect(session.settings!['reasoning_effort']!.value, 'high');

      // Another of them goes the way the first one did.
      await session.setSetting(
        AcpSettingIds.model,
        '["deepseek-account","deepseek-v4-pro"]',
      );
      expect(agent.calls.last.params, {
        'sessionId': 's-1',
        'configId': 'model',
        'value': '["deepseek-account","deepseek-v4-pro"]',
      });
      expect(
        session.settings![AcpSettingIds.model]!.value,
        '["deepseek-account","deepseek-v4-pro"]',
      );
    },
  );

  test('what the agent says later takes the place of what it said', () async {
    opening = fullSession();
    await connect();

    // Said as an agent says it on the wire.
    Future<void> says(Map<String, dynamic> update) =>
        agent.connection.sessionUpdate(
          SessionNotification(
            sessionId: 's-1',
            update: UnknownSessionUpdate(rawJson: update),
          ),
        );
    final before = events.whereType<AcpSettings>().length;

    await says({
      'sessionUpdate': 'config_option_update',
      'configOptions': [
        {
          'id': 'effort',
          'name': 'Effort',
          'type': 'select',
          'currentValue': 'low',
          'options': [
            {'value': 'low', 'name': 'Low'},
          ],
        },
        {
          'id': 'sandbox',
          'name': 'Sandbox',
          'type': 'boolean',
          'currentValue': false,
        },
      ],
    });
    await answered();
    expect(session.settings!['effort']!.value, 'low');
    expect(session.settings!['sandbox']!.value, 'false');

    await says({
      'sessionUpdate': 'current_mode_update',
      'currentModeId': 'plan',
    });
    await answered();
    expect(session.settings![AcpSettingIds.mode]!.value, 'plan');

    // Kinds of update this library does not know: read as they come.
    await says({
      'sessionUpdate': 'current_model_update',
      'currentModelId': 'sonnet',
    });
    await answered();
    expect(session.settings![AcpSettingIds.model]!.value, 'sonnet');

    await says({
      'sessionUpdate': 'available_models_update',
      'availableModels': [
        {'modelId': 'haiku', 'name': 'Haiku'},
      ],
    });
    await answered();
    expect(
      session.settings![AcpSettingIds.model]!.options.map(
        (option) => option.value,
      ),
      ['haiku'],
    );
    expect(events.skip(before).whereType<AcpSettings>(), hasLength(4));
  });
}
