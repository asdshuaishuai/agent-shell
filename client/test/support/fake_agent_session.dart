import 'dart:async';

import 'package:agent_shell_mvp/services/acp_session.dart';

/// A session that is already connected and never talks to an agent. A test
/// feeds events in with [emit] and reads back what the page sent.
class FakeAgentSession implements AgentSession {
  final _events = StreamController<AcpEvent>.broadcast();

  /// Everything the page asked the agent.
  final List<String> prompts = [];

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
  Future<void> dispose() => _events.close();
}
