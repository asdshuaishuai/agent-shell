import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/agent_settings_store.dart';
import 'package:agent_shell_mvp/workbench/chat_item.dart';
import 'package:agent_shell_mvp/workbench/task_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';

/// Lets the events already sent reach the controller, and whatever they made
/// it ask for come back: a stream delivers on a later turn of the event loop.
Future<void> delivered() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// A setting with the choices [values], [value] being the one in effect.
AcpSetting settingOf(
  String id,
  List<String> values, {
  String? value,
  bool pending = false,
}) => AcpSetting(
  id: id,
  name: id,
  value: value ?? values.first,
  pending: pending,
  options: [
    for (final option in values) AcpSettingOption(value: option, name: option),
  ],
);

void main() {
  final app = MiniApp(
    id: 'step',
    name: 'StepCode',
    kind: MiniAppKind.acp,
    accentHex: '#7C3AED',
    acp: const AcpSpec(
      transport: AcpTransportKind.websocket,
      target: 'ws://127.0.0.1:8799/step',
    ),
  );

  late AgentSettingsStore store;
  late FakeAgentSession session;

  /// What is handed to the tasks opened after the first, in order.
  late List<FakeAgentSession> nextSessions;
  late TaskController task;
  late List<TaskController> created;

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    store = AgentSettingsStore.inMemory();
    session = FakeAgentSession();
    nextSessions = [];
    created = [];
  });

  tearDown(() async {
    for (final controller in created.reversed) {
      await controller.close();
    }
  });

  /// A task on [session], connected.
  Future<TaskController> open() async {
    final controller = TaskController(
      app: app,
      sessionFactory: (app, target) async =>
          nextSessions.isEmpty ? session : nextSessions.removeAt(0),
      settingsStore: store,
    );
    created.add(controller);
    await controller.connect();
    return controller;
  }

  /// Has the session say its settings: held, and told.
  void says(AcpSettings settings) {
    session.settings = settings;
    session.emit(settings);
  }

  /// Opens another task in the same tab, on the next session.
  Future<void> switchTo(FakeAgentSession next) async {
    nextSessions.add(next);
    await task.open(
      const WorkspaceSelection(cwd: '/work', workspaceName: 'work'),
    );
  }

  test(
    'what the session offers is what the task shows, from the start',
    () async {
      session.settings = AcpSettings([
        settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
        settingOf(AcpSettingIds.thinking, ['default', 'high']),
      ]);
      task = await open();

      expect(task.settings, same(session.settings));
      expect(task.model, 'a');
    },
  );

  test('a task whose agent says nothing shows nothing', () async {
    task = await open();
    expect(task.settings, isNull);
    expect(task.model, isNull);
  });

  test(
    'a change is asked of the session, kept for the agent, and shown',
    () async {
      session.settings = AcpSettings([
        settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
      ]);
      task = await open();
      var told = 0;
      task.addListener(() => told++);
      final before = task.items.length;

      expect(await task.setSetting(AcpSettingIds.model, 'b'), isTrue);
      await delivered();
      expect(session.settingCalls, [(id: 'model', value: 'b')]);
      expect(task.model, 'b');
      expect(store.choicesFor('step')['model'], 'b');
      expect(told, greaterThan(0));
      // Nothing of it is said in the conversation: it went as asked.
      expect(task.items.length, before);
    },
  );

  test('what the session will not do is said in the conversation', () async {
    session.settings = AcpSettings([
      settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
    ]);
    task = await open();

    session.failSettingWith = const AcpException('Model is not available');
    expect(await task.setSetting(AcpSettingIds.model, 'b'), isFalse);
    await delivered();
    final notice = task.items.last;
    expect(notice.kind, ChatItemKind.notice);
    expect(
      notice.text,
      AppStrings.current.t(
        'workbench.settingFailed',
        args: {'setting': 'Model', 'error': 'Model is not available'},
      ),
    );
    // Not in effect, and not what the user wants for the next task.
    expect(task.model, 'a');
    expect(task.settings![AcpSettingIds.model]!.changing, isFalse);
    expect(store.choicesFor('step').values, isEmpty);
  });

  test(
    'an option the agent names itself is named so in the conversation',
    () async {
      session.settings = AcpSettings([
        const AcpSetting(
          id: 'effort',
          name: 'Effort',
          value: 'low',
          options: [AcpSettingOption(value: 'low', name: 'Low')],
        ),
      ]);
      task = await open();

      session.failSettingWith = const AcpException('no');
      await task.setSetting('effort', 'low');
      await delivered();
      expect(task.items.last.text, startsWith('Effort was not changed: no'));
    },
  );

  test('a task without a session changes nothing, and says nothing', () async {
    session.settings = AcpSettings([
      settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
    ]);
    task = await open();
    final before = task.items.length;
    session.emit(const AcpDisconnected());
    await delivered();

    expect(await task.setSetting(AcpSettingIds.model, 'b'), isFalse);
    expect(session.settingCalls, isEmpty);
    expect(task.model, 'a', reason: 'what was in effect is still shown');
    expect(task.items.length, before + 1, reason: 'only that it went');
  });

  test('the settings stay after the session is gone', () async {
    session.settings = AcpSettings([
      settingOf(AcpSettingIds.model, ['a']),
    ]);
    task = await open();
    session.emit(const AcpDisconnected());
    await delivered();

    expect(task.model, 'a');
    expect(task.session, isNull);
  });

  test('what the session says later is what the task shows', () async {
    session.settings = AcpSettings([
      settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
    ]);
    task = await open();

    says(
      AcpSettings([
        settingOf(AcpSettingIds.model, ['a', 'b'], value: 'b'),
      ]),
    );
    await delivered();
    expect(task.model, 'b');
  });

  test('a choice from before is asked of the next task by itself', () async {
    store
      ..remember('step', AcpSettingIds.model, 'b')
      ..remember('step', AcpSettingIds.thinking, 'high')
      ..remember('step', AcpSettingIds.permission, 'plan')
      ..remember('other', AcpSettingIds.model, 'z');
    session.settings = AcpSettings([
      settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
      settingOf(AcpSettingIds.thinking, ['default', 'low', 'high']),
      settingOf(AcpSettingIds.permission, ['default', 'plan']),
    ]);
    task = await open();
    await delivered();

    expect(session.settingCalls, [
      (id: 'model', value: 'b'),
      (id: 'thinking', value: 'high'),
      (id: 'permission', value: 'plan'),
    ]);
    expect(task.model, 'b');
    // Asked for the task, not chosen by the user: nothing new to keep.
    expect(store.choicesFor('step').values, {
      'model': 'b',
      'thinking': 'high',
      'permission': 'plan',
    });
  });

  test(
    'a choice the agent no longer offers is left alone, and not asked again',
    () async {
      store.remember('step', AcpSettingIds.model, 'gone');
      session.settings = AcpSettings([
        settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
      ]);
      task = await open();
      // Said again, as it is after every turn.
      says(
        AcpSettings([
          settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
        ]),
      );
      await delivered();

      expect(session.settingCalls, isEmpty);
      expect(task.model, 'a');
    },
  );

  test('a remembered model waits until the agent says which it has', () async {
    store.remember('step', AcpSettingIds.model, 'b');
    // What StepCode offers while it is still asking which models there are.
    session.settings = AcpSettings([
      const AcpSetting(id: 'model', name: 'Model', options: []),
      settingOf(AcpSettingIds.thinking, ['default', 'high']),
    ]);
    task = await open();
    expect(session.settingCalls, isEmpty);

    says(
      AcpSettings([
        settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
        settingOf(AcpSettingIds.thinking, ['default', 'high']),
      ]),
    );
    await delivered();
    expect(session.settingCalls, [(id: 'model', value: 'b')]);
    expect(task.model, 'b');
  });

  test(
    'a choice from before that is already in effect is not asked for',
    () async {
      store.remember('step', AcpSettingIds.model, 'a');
      session.settings = AcpSettings([
        settingOf(AcpSettingIds.model, ['a', 'b'], value: 'a'),
      ]);
      task = await open();
      await delivered();

      expect(session.settingCalls, isEmpty);
    },
  );

  test(
    'another task in the same tab starts from what its session says',
    () async {
      store.remember('step', AcpSettingIds.model, 'b');
      session.settings = AcpSettings([
        settingOf(AcpSettingIds.model, ['a', 'b'], value: 'b'),
      ]);
      task = await open();
      expect(task.model, 'b');

      // What was in effect belongs to the task that was open: it goes with it.
      await switchTo(FakeAgentSession());
      expect(task.model, isNull);
    },
  );
}
