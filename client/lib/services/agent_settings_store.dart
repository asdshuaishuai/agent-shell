import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'acp_session.dart';

/// What the user last chose for the sessions of one agent, by setting.
@immutable
class AgentChoices {
  const AgentChoices([this.values = const {}]);

  static const none = AgentChoices();

  final Map<String, String> values;

  String? operator [](String id) => values[id];

  AgentChoices withValue(String id, String value) =>
      AgentChoices(Map.unmodifiable({...values, id: value}));

  /// From what was kept, or null when it is not one.
  static AgentChoices? fromJson(Object? json) {
    if (json is! Map) return null;
    final values = <String, String>{};
    for (final entry in json.entries) {
      final id = entry.key;
      final value = entry.value;
      if (id is! String || value is! String) continue;
      if (AcpSettingIds.wellKnown.contains(id)) values[id] = value;
    }
    return AgentChoices(Map.unmodifiable(values));
  }

  Map<String, String> toJson() => values;
}

/// The choices the user made for each agent, kept between runs: the next task
/// of an agent starts where the last one was left.
class AgentSettingsStore {
  AgentSettingsStore._(this._prefs, this._choices);

  static const storageKey = 'agent_settings_v1';

  /// One that starts from [choices] and writes nothing down, for tests.
  AgentSettingsStore.inMemory([Map<String, AgentChoices> choices = const {}])
    : this._(null, Map.of(choices));

  final SharedPreferences? _prefs;
  final Map<String, AgentChoices> _choices;

  /// Reads what was kept; a first start has nothing.
  static Future<AgentSettingsStore> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      final choices = <String, AgentChoices>{};
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final agentId = entry.key;
            final parsed = AgentChoices.fromJson(entry.value);
            if (agentId is! String || parsed == null) continue;
            choices[agentId] = parsed;
          }
        }
      }
      return AgentSettingsStore._(prefs, choices);
    } on Object {
      // No preferences on this platform, or none readable: only this run.
      return AgentSettingsStore.inMemory();
    }
  }

  /// What was last chosen for [agentId]; nothing once there was none.
  AgentChoices choicesFor(String agentId) =>
      _choices[agentId] ?? AgentChoices.none;

  /// Keeps [value] as what the user wants for [id] of [agentId].
  void remember(String agentId, String id, String value) {
    if (!AcpSettingIds.wellKnown.contains(id)) return;
    _choices[agentId] = choicesFor(agentId).withValue(id, value);
    _save();
  }

  /// Forgets every choice made for an agent that is gone from the app.
  void forgetAgent(String agentId) {
    if (_choices.remove(agentId) == null) return;
    _save();
  }

  Future<void> _save() async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      await prefs.setString(
        storageKey,
        jsonEncode({
          for (final entry in _choices.entries) entry.key: entry.value.toJson(),
        }),
      );
    } on Object {
      // The choices are a convenience; failing to keep them is not worth
      // telling.
    }
  }
}
