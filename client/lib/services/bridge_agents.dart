import 'dart:convert';
import 'dart:io';

import '../models/mini_app.dart';
import 'bridge_credentials.dart';

/// One agent exposed by the unified Agent Shell bridge plugin.
///
/// The bridge listens on a single port and tells agents apart by path, so the
/// client only needs the path and the `/workspaces?agent=` id of a transport.
class BridgeAgent {
  const BridgeAgent({
    required this.id,
    required this.path,
    required this.displayName,
    required this.defaultName,
    required this.accentHex,
    required this.iconAsset,
    required this.subtitleKey,
    required this.titleKey,
    required this.urlKey,
    required this.hintKey,
    required this.invalidKey,
    required this.transport,
    this.usesStepProtocol = false,
    this.supportsWeb = false,
  });

  /// Id used by `/workspaces?agent=<id>` and `/health`.
  final String id;

  /// WebSocket path of this agent on the bridge port.
  final String path;

  /// Human-facing name; never translated (product name).
  final String displayName;

  /// Default mini-app name when adding this agent.
  final String defaultName;

  final String accentHex;
  final String iconAsset;

  /// i18n key for the connect-sheet subtitle.
  final String subtitleKey;
  final String titleKey;
  final String urlKey;
  final String hintKey;
  final String invalidKey;

  /// Transport stored on [MiniApp.acp] for this agent.
  final AcpTransportKind transport;

  /// Step speaks its own SDK protocol; every other agent speaks ACP.
  final bool usesStepProtocol;

  /// ZCode also has a Web mini-app mode.
  final bool supportsWeb;

  static const int defaultPort = 8790;

  static const zcode = BridgeAgent(
    id: 'zcode',
    path: '/zcode',
    displayName: 'ZCode',
    defaultName: 'ZCode',
    accentHex: '#52525B',
    iconAsset: 'assets/agents/zcode.png',
    subtitleKey: 'home.addZcodeHint',
    titleKey: 'addZcodePlugin.title',
    urlKey: 'addZcodePlugin.url',
    hintKey: 'addZcodePlugin.hint',
    invalidKey: 'addZcodePlugin.invalid',
    transport: AcpTransportKind.zcode,
    supportsWeb: true,
  );
  static const step = BridgeAgent(
    id: 'step',
    path: '/step',
    displayName: 'StepCode',
    defaultName: 'StepCode',
    accentHex: '#D97706',
    iconAsset: 'assets/agents/stepcode.png',
    subtitleKey: 'home.addStepHint',
    titleKey: 'addStep.title',
    urlKey: 'addStep.url',
    hintKey: 'addStep.hint',
    invalidKey: 'addStep.invalid',
    transport: AcpTransportKind.step,
    usesStepProtocol: true,
  );
  static const mcode = BridgeAgent(
    id: 'mcode',
    path: '/mcode',
    displayName: 'MiniMax Code',
    defaultName: 'MiniMax Code',
    accentHex: '#2563EB',
    iconAsset: 'assets/agents/mcode.png',
    subtitleKey: 'home.addMcodeHint',
    titleKey: 'addMcode.title',
    urlKey: 'addMcode.url',
    hintKey: 'addMcode.hint',
    invalidKey: 'addMcode.invalid',
    transport: AcpTransportKind.mcode,
  );
  static const dsh = BridgeAgent(
    id: 'dsh',
    path: '/dsh',
    displayName: 'DeepSeek Harness',
    defaultName: 'dsh',
    accentHex: '#0F766E',
    iconAsset: 'assets/agents/dsh.png',
    subtitleKey: 'home.addDshHint',
    titleKey: 'addDshPlugin.title',
    urlKey: 'addDshPlugin.url',
    hintKey: 'addDshPlugin.hint',
    invalidKey: 'addDshPlugin.invalid',
    transport: AcpTransportKind.dsh,
  );
  static const claude = BridgeAgent(
    id: 'claude',
    path: '/claude',
    displayName: 'Claude Code',
    defaultName: 'Claude Code',
    accentHex: '#D97757',
    iconAsset: 'assets/agents/claude.png',
    subtitleKey: 'home.addClaudeHint',
    titleKey: 'addClaude.title',
    urlKey: 'addClaude.url',
    hintKey: 'addClaude.hint',
    invalidKey: 'addClaude.invalid',
    transport: AcpTransportKind.claude,
  );
  static const codex = BridgeAgent(
    id: 'codex',
    path: '/codex',
    displayName: 'Codex',
    defaultName: 'Codex',
    accentHex: '#10A37F',
    iconAsset: 'assets/agents/codex.png',
    subtitleKey: 'home.addCodexHint',
    titleKey: 'addCodex.title',
    urlKey: 'addCodex.url',
    hintKey: 'addCodex.hint',
    invalidKey: 'addCodex.invalid',
    transport: AcpTransportKind.codex,
  );

  static const all = [zcode, step, mcode, dsh, claude, codex];

  static BridgeAgent? forTransport(AcpTransportKind? kind) => switch (kind) {
    AcpTransportKind.step => step,
    AcpTransportKind.zcode => zcode,
    AcpTransportKind.mcode => mcode,
    AcpTransportKind.dsh => dsh,
    AcpTransportKind.claude => claude,
    AcpTransportKind.codex => codex,
    _ => null,
  };

  /// The agent a URL points at, when its path is one of ours on a bridge.
  ///
  /// A generic WebSocket app can address a bridge agent by path (for example
  /// `ws://host:8790/dsh`) without carrying the agent's transport kind.
  static BridgeAgent? forPath(String? path) {
    if (path == null) return null;
    for (final agent in all) {
      if (agent.path == path) return agent;
    }
    return null;
  }

  /// Whether a URL addresses a bridge agent by its path, as a generic
  /// WebSocket app can (`ws://host:8790/dsh`). Only a bridge target uses a
  /// bridge token.
  static bool isBridgeTarget(String target) {
    final uri = Uri.tryParse(target.trim());
    if (uri == null) return false;
    return forPath(uri.path) != null;
  }

  String url(String host, {int port = defaultPort}) => 'ws://$host:$port$path';

  String get loopbackUrl => url('127.0.0.1');
}

/// Result of probing the bridge plugin installed on this machine.
class BridgeProbeResult {
  const BridgeProbeResult({
    required this.endpoint,
    required this.agents,
    this.token,
  });

  /// `ws://127.0.0.1:8790`, without an agent path.
  final String endpoint;

  final Set<String> agents;

  /// Token read from `~/.agent-shell/bridge-token` when the local bridge
  /// answered with it. It is offered to the credential store, never put in a
  /// URL.
  final String? token;

  bool has(BridgeAgent agent) => agents.contains(agent.id);

  /// The agent's WebSocket URL on this bridge. Carries no token: the client
  /// sends it as a header, looked up by host and port.
  String urlFor(BridgeAgent agent) => '$endpoint${agent.path}';
}

/// Looks for a bridge plugin listening on loopback.
///
/// A machine that has the plugin installed answers `GET /health` with the
/// agents it exposes, so a local connection can be pre-filled with 127.0.0.1
/// instead of asking the user to type an address.
class BridgeProbe {
  static Future<Map<String, dynamic>?> _health(
    HttpClient client,
    int port,
    String? token,
    Duration timeout,
  ) async {
    final uri = Uri.parse('http://127.0.0.1:$port/health');
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (token != null && token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.drain();
      return null;
    }
    final body = await utf8.decoder.bind(response).join().timeout(timeout);
    final decoded = jsonDecode(body);
    return decoded is Map ? decoded.cast<String, dynamic>() : null;
  }

  static Future<BridgeProbeResult?> detect({
    int port = BridgeAgent.defaultPort,
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      // Desktop builds can read the token the local plugins generated;
      // mobile builds cannot and pair by pasting it once instead.
      var token = await BridgeCredentials.localToken();
      var decoded = await _health(client, port, token, timeout);
      if (decoded == null && token != null) {
        // The file may exist while the bridge is still anonymous.
        final anonymous = await _health(client, port, null, timeout);
        if (anonymous != null) {
          token = null;
          decoded = anonymous;
        }
      }
      if (decoded == null) return null;
      final rawAgents = decoded['agents'];
      final agents = rawAgents is Map
          ? rawAgents.keys.map((key) => '$key').toSet()
          : const <String>{};
      return BridgeProbeResult(
        endpoint: 'ws://127.0.0.1:$port',
        agents: agents,
        token: token,
      );
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
