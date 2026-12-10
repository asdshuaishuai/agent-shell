import 'dart:convert';

enum MiniAppKind { web, acp }

enum WebTransportKind { direct, tether }

enum AcpTransportKind {
  local,
  websocket,
  http,
  step,
  zcode,
  mcode,
  dsh,
  claude,
  codex,
}

class WebSpec {
  const WebSpec({
    required this.transport,
    this.url,
    this.pairing,
    this.lastUrl,
  });

  final WebTransportKind transport;

  /// Direct web URL. Used when [transport] is [WebTransportKind.direct].
  final String? url;

  /// `endpointId#code` pairing string. Used when [transport] is
  /// [WebTransportKind.tether].
  final String? pairing;

  /// Last URL loaded inside the mini-app, used to restore SPA state.
  final String? lastUrl;

  WebSpec copyWith({String? lastUrl}) => WebSpec(
    transport: transport,
    url: url,
    pairing: pairing,
    lastUrl: lastUrl ?? this.lastUrl,
  );

  Map<String, dynamic> toJson() => {
    'transport': transport.name,
    if (url != null) 'url': url,
    if (pairing != null) 'pairing': pairing,
    if (lastUrl != null) 'lastUrl': lastUrl,
  };

  factory WebSpec.fromJson(Map<String, dynamic> json) => WebSpec(
    transport: WebTransportKind.values.byName(
      json['transport'] as String? ?? 'direct',
    ),
    url: json['url'] as String?,
    pairing: json['pairing'] as String?,
    lastUrl: json['lastUrl'] as String?,
  );
}

class AcpSpec {
  const AcpSpec({
    required this.transport,
    required this.target,
    this.args = const [],
    this.cwd,
  });

  final AcpTransportKind transport;

  /// For [AcpTransportKind.local], a known agent id (`dsh`, `kimi`) or an
  /// executable path. For WebSocket/HTTP, the endpoint URL.
  final String target;

  final List<String> args;
  final String? cwd;

  Map<String, dynamic> toJson() => {
    'transport': transport.name,
    'target': target,
    if (args.isNotEmpty) 'args': args,
    if (cwd != null) 'cwd': cwd,
  };

  factory AcpSpec.fromJson(Map<String, dynamic> json) => AcpSpec(
    transport: AcpTransportKind.values.byName(
      json['transport'] as String? ?? 'local',
    ),
    target: json['target'] as String? ?? '',
    args: (json['args'] as List?)?.cast<String>() ?? const [],
    cwd: json['cwd'] as String?,
  );
}

class MiniApp {
  const MiniApp({
    required this.id,
    required this.name,
    required this.kind,
    required this.accentHex,
    this.web,
    this.acp,
    this.iconFile,
  });

  final String id;
  final String name;
  final MiniAppKind kind;
  final String accentHex;
  final WebSpec? web;
  final AcpSpec? acp;

  /// File name inside the app's icon cache directory, resolved at runtime by
  /// `IconResolver.pathFor`. Null keeps the generated initials avatar.
  final String? iconFile;

  MiniApp copyWith({
    String? name,
    WebSpec? web,
    AcpSpec? acp,
    String? iconFile,
  }) => MiniApp(
    id: id,
    name: name ?? this.name,
    kind: kind,
    accentHex: accentHex,
    web: web ?? this.web,
    acp: acp ?? this.acp,
    iconFile: iconFile ?? this.iconFile,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'accentHex': accentHex,
    if (web != null) 'web': web!.toJson(),
    if (acp != null) 'acp': acp!.toJson(),
    if (iconFile != null) 'iconFile': iconFile,
  };

  factory MiniApp.fromJson(Map<String, dynamic> json) => MiniApp(
    id: json['id'] as String,
    name: json['name'] as String,
    kind: MiniAppKind.values.byName(json['kind'] as String? ?? 'web'),
    accentHex: json['accentHex'] as String? ?? '#4F46E5',
    web: json['web'] == null
        ? null
        : WebSpec.fromJson((json['web'] as Map).cast<String, dynamic>()),
    acp: json['acp'] == null
        ? null
        : AcpSpec.fromJson((json['acp'] as Map).cast<String, dynamic>()),
    iconFile: json['iconFile'] as String?,
  );

  String encode() => jsonEncode(toJson());
}
