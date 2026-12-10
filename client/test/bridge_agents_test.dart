import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/bridge_agents.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps transports to bridge agents', () {
    expect(BridgeAgent.forTransport(AcpTransportKind.step)?.id, 'step');
    expect(BridgeAgent.forTransport(AcpTransportKind.zcode)?.id, 'zcode');
    expect(BridgeAgent.forTransport(AcpTransportKind.mcode)?.id, 'mcode');
    expect(BridgeAgent.forTransport(AcpTransportKind.dsh)?.id, 'dsh');
    expect(BridgeAgent.forTransport(AcpTransportKind.claude)?.id, 'claude');
    expect(BridgeAgent.forTransport(AcpTransportKind.codex)?.id, 'codex');
    expect(BridgeAgent.forTransport(AcpTransportKind.websocket), isNull);
    expect(BridgeAgent.forTransport(AcpTransportKind.local), isNull);
    expect(BridgeAgent.forTransport(null), isNull);
  });

  test('step keeps its own protocol, zcode speaks ACP', () {
    expect(BridgeAgent.step.usesStepProtocol, isTrue);
    expect(BridgeAgent.zcode.usesStepProtocol, isFalse);
    expect(BridgeAgent.mcode.usesStepProtocol, isFalse);
    expect(BridgeAgent.dsh.usesStepProtocol, isFalse);
    expect(BridgeAgent.claude.usesStepProtocol, isFalse);
    expect(BridgeAgent.codex.usesStepProtocol, isFalse);
  });

  test('one port, one path per agent', () {
    expect(BridgeAgent.step.loopbackUrl, 'ws://127.0.0.1:8790/step');
    expect(BridgeAgent.zcode.loopbackUrl, 'ws://127.0.0.1:8790/zcode');
    expect(BridgeAgent.mcode.loopbackUrl, 'ws://127.0.0.1:8790/mcode');
    expect(BridgeAgent.dsh.loopbackUrl, 'ws://127.0.0.1:8790/dsh');
    expect(BridgeAgent.claude.loopbackUrl, 'ws://127.0.0.1:8790/claude');
    expect(BridgeAgent.codex.loopbackUrl, 'ws://127.0.0.1:8790/codex');
    expect(
      BridgeAgent.zcode.url('192.168.1.10'),
      'ws://192.168.1.10:8790/zcode',
    );
  });

  test('a probe result builds per-agent urls', () {
    const result = BridgeProbeResult(
      endpoint: 'ws://127.0.0.1:8790',
      agents: {'step', 'zcode'},
    );
    expect(result.has(BridgeAgent.zcode), isTrue);
    expect(result.has(BridgeAgent.mcode), isFalse);
    expect(result.urlFor(BridgeAgent.step), 'ws://127.0.0.1:8790/step');
  });
}
