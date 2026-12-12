import 'dart:async';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';

/// A session that is already connected and never talks to an agent. A test
/// feeds events in with [emit] and reads back what the page sent.
class FakeAgentSession implements AgentSession {
  final _events = StreamController<AcpEvent>.broadcast();

  /// Everything the page asked the agent.
  final List<String> prompts = [];

  /// What the agent offers and what is in effect; null until a test says.
  @override
  AcpSettings? settings;

  /// Every change the page asked for, in order.
  final List<({String id, String value})> settingCalls = [];

  /// What [setSetting] fails with. Null, the default: the agent takes the
  /// change and says so, as a real one does.
  Object? failSettingWith;

  @override
  Stream<AcpEvent> get events => _events.stream;

  @override
  String? sessionId = 'fake-session';

  @override
  bool isConnected = true;

  @override
  String get diagnostic => '';

  /// Hands [event] to the page as if the agent had sent it.
  void emit(AcpEvent event) => _events.add(event);

  @override
  Future<void> sendPrompt(String text) async {
    prompts.add(text);
  }

  @override
  Future<void> cancel() async {}

  @override
  Future<void> respondPermission(String requestId, String optionId) async {}

  @override
  Future<void> cancelPermission(String requestId) async {}

  @override
  Future<void> setSetting(String id, String value) async {
    settingCalls.add((id: id, value: value));
    final failure = failSettingWith;
    if (failure != null) throw failure;
    final setting = settings?[id];
    if (setting == null ||
        !setting.options.any((option) => option.value == value)) {
      throw AcpException(AppStrings.current.t('workbench.settingNotOffered'));
    }
    settings = settings!.withSetting(setting.copyWith(value: value));
    emit(settings!);
  }

  @override
  Future<void> dispose() => _events.close();
}
