import 'package:agent_shell_mvp/services/acp_session.dart';

import 'fake_agent_session.dart';

/// A workbench-facing v2 session fake. The raw wire contract is covered by
/// `FakeAcpV2Agent`; this fake records the optional capabilities the controller
/// uses without opening a transport.
class FakeV2Session extends FakeAgentSession
    implements
        AcpV2ProtocolSession,
        AcpIdempotentPromptSession,
        AcpCloseableSession {
  final promptKeys = <String>[];
  int cancelCalls = 0;
  bool remoteClosed = false;

  @override
  int get acpMajorVersion => 2;

  int get protocolVersion => acpMajorVersion;

  @override
  Future<void> sendPromptWithKey(String text, String idempotencyKey) async {
    promptKeys.add(idempotencyKey);
    prompts.add(text);
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
  }

  @override
  Future<void> closeRemoteSession() async {
    remoteClosed = true;
  }
}
