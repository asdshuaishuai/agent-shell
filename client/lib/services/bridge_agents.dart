import 'dart:convert';
import 'dart:io';

import '../models/mini_app.dart';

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

  /// Token from `~/.agent-shell/bridge-token` when the bridge requires auth.
  final String? token;

  bool has(BridgeAgent agent) => agents.contains(agent.id);

  String urlFor(BridgeAgent agent) {
    final url = '$endpoint${agent.path}';
    final value = token;
    if (value == null || value.isEmpty) return url;
    return '$url?token=${Uri.encodeQueryComponent(value)}';
  }
}

/// Looks for a bridge plugin listening on loopback.
///
/// A machine that has the plugin installed answers `GET /health` with the
/// agents it exposes, so a local connection can be pre-filled with 127.0.0.1
/// instead of asking the user to type an address.
class BridgeProbe {
  /// Desktop builds can read the bridge token the plugins generated. Mobile
  /// builds cannot, so a strict bridge is paired by pasting the token once.
  static Future<String?> _localToken() async {
    if (Platform.isIOS || Platform.isAndroid) return null;
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return null;
    try {
      final token = await File('$home/.agent-shell/bridge-token')
          .readAsString()
          .timeout(const Duration(milliseconds: 300));
      final trimmed = token.trim();
      if (trimmed.isEmpty || trimmed.length > 512) return null;
      return trimmed;
    } on Object {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _health(
    HttpClient client,
    int port,
    String? token,
    Duration timeout,
  ) async {
    final uri = Uri.parse('http://127.0.0.1:$port/health')
        .replace(queryParameters: token == null ? null : {'token': token});
    final request = await client.getUrl(uri);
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
      var token = await _localToken();
      var decoded = await _health(client, port, token, timeout);
      if (decoded == null && token != null) {
        // The file may exist while the bridge is still anonymous.
        token = null;
        decoded = await _health(client, port, null, timeout);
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
