import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/tether_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('MiniApp JSON round-trip for web direct', () {
    const app = MiniApp(
      id: 'qoder',
      name: 'Qoder',
      kind: MiniAppKind.web,
      accentHex: '#6C5CE7',
      web: WebSpec(
        transport: WebTransportKind.direct,
        url: 'https://qoder.com/',
        lastUrl: 'https://qoder.com/chat',
      ),
      iconFile: 'icon_qoder.png',
    );
    final decoded = MiniApp.fromJson(app.toJson());
    expect(decoded.id, app.id);
    expect(decoded.name, app.name);
    expect(decoded.kind, MiniAppKind.web);
    expect(decoded.web?.transport, WebTransportKind.direct);
    expect(decoded.web?.url, 'https://qoder.com/');
    expect(decoded.web?.lastUrl, 'https://qoder.com/chat');
    expect(decoded.iconFile, 'icon_qoder.png');
  });

  test('MiniApp JSON round-trip for tether web', () {
    const app = MiniApp(
      id: 'dsh',
      name: 'dsh',
      kind: MiniAppKind.web,
      accentHex: '#0E7490',
      web: WebSpec(
        transport: WebTransportKind.tether,
        pairing: 'abc123#456789',
      ),
    );
    final decoded = MiniApp.fromJson(app.toJson());
    expect(decoded.web?.transport, WebTransportKind.tether);
    expect(decoded.web?.pairing, 'abc123#456789');
  });

  test('MiniApp JSON round-trip for local and remote ACP', () {
    const local = MiniApp(
      id: 'dsh-acp',
      name: 'dsh ACP',
      kind: MiniAppKind.acp,
      accentHex: '#0F766E',
      acp: AcpSpec(
        transport: AcpTransportKind.local,
        target: 'dsh',
        args: ['--profile', 'acp'],
      ),
    );
    final decodedLocal = MiniApp.fromJson(local.toJson());
    expect(decodedLocal.acp?.transport, AcpTransportKind.local);
    expect(decodedLocal.acp?.target, 'dsh');
    expect(decodedLocal.acp?.args, ['--profile', 'acp']);

    const remote = MiniApp(
      id: 'remote',
      name: 'Remote',
      kind: MiniAppKind.acp,
      accentHex: '#7C3AED',
      acp: AcpSpec(
        transport: AcpTransportKind.websocket,
        target: 'wss://example.com/acp',
      ),
    );
    final decodedRemote = MiniApp.fromJson(remote.toJson());
    expect(decodedRemote.acp?.transport, AcpTransportKind.websocket);
    expect(decodedRemote.acp?.target, 'wss://example.com/acp');
  });

  test('TetherPairing parses endpoint and six-digit code', () {
    final pairing = TetherPairing.parse('endpoint-id#123456');
    expect(pairing.endpointId, 'endpoint-id');
    expect(pairing.code, '123456');
  });

  test('TetherPairing accepts a bare endpoint id', () {
    final pairing = TetherPairing.parse('endpoint-id');
    expect(pairing.endpointId, 'endpoint-id');
    expect(pairing.code, isNull);
  });

  test('TetherPairing rejects a non-six-digit code', () {
    expect(
      () => TetherPairing.parse('endpoint-id#12'),
      throwsA(isA<TetherException>()),
    );
  });
}
