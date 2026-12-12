import 'dart:convert';

import 'package:agent_shell_mvp/services/agent_settings_store.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('what is chosen for an agent is kept for it, and only that', () {
    final store = AgentSettingsStore.inMemory();
    expect(store.choicesFor('step').values, isEmpty);

    store
      ..remember('step', AcpSettingIds.model, 'b')
      ..remember('step', AcpSettingIds.thinking, 'high')
      ..remember('claude', AcpSettingIds.model, 'opus');
    expect(store.choicesFor('step').values, {'model': 'b', 'thinking': 'high'});
    expect(store.choicesFor('claude')['model'], 'opus');

    // Chosen again, the newer choice stands.
    store.remember('step', AcpSettingIds.model, 'a');
    expect(store.choicesFor('step')['model'], 'a');

    // Whatever else an agent offers is not kept between runs.
    store.remember('step', 'effort', 'low');
    expect(store.choicesFor('step')['effort'], isNull);
  });

  test('an agent gone from the app takes its choices with it', () {
    final store = AgentSettingsStore.inMemory({
      'step': const AgentChoices({'model': 'b'}),
      'claude': const AgentChoices({'model': 'opus'}),
    });
    store.forgetAgent('step');
    expect(store.choicesFor('step').values, isEmpty);
    expect(store.choicesFor('claude')['model'], 'opus');
  });

  test('what was kept is read back, and what cannot be is left out', () async {
    SharedPreferences.setMockInitialValues({
      AgentSettingsStore.storageKey: jsonEncode({
        'step': {'model': 'b', 'effort': 'low'},
        'claude': {'mode': 'plan'},
        'broken': 'nope',
        'worse': ['no'],
      }),
    });

    final store = await AgentSettingsStore.load();
    expect(store.choicesFor('step').values, {'model': 'b'});
    expect(store.choicesFor('claude')['mode'], 'plan');
    expect(store.choicesFor('broken').values, isEmpty);
    expect(store.choicesFor('worse').values, isEmpty);

    // And written back as it is now.
    store.forgetAgent('claude');
    await Future<void>.delayed(Duration.zero);
    final again = await AgentSettingsStore.load();
    expect(again.choicesFor('step')['model'], 'b');
    expect(again.choicesFor('claude').values, isEmpty);

    again.remember('step', AcpSettingIds.permission, 'acceptEdits');
    await Future<void>.delayed(Duration.zero);
    final third = await AgentSettingsStore.load();
    expect(third.choicesFor('step').values, {
      'model': 'b',
      'permission': 'acceptEdits',
    });
  });

  test(
    'a first start, and a file that is not one, start from nothing',
    () async {
      SharedPreferences.setMockInitialValues({});
      expect(
        (await AgentSettingsStore.load()).choicesFor('step').values,
        isEmpty,
      );

      for (final kept in ['{ not json', '[1, 2]', '"text"', 'null']) {
        SharedPreferences.setMockInitialValues({
          AgentSettingsStore.storageKey: kept,
        });
        final store = await AgentSettingsStore.load();
        expect(store.choicesFor('step').values, isEmpty, reason: kept);
        store.remember('step', AcpSettingIds.model, 'b');
        expect(store.choicesFor('step')['model'], 'b');
      }
    },
  );
}
