import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:acp_dart/acp_dart.dart';

import '../models/mini_app.dart';
import 'bridge_agents.dart';
import 'bridge_credentials.dart';
import 'local_agents.dart';
import 'transport_security.dart';

const _maxTransportFrameBytes = 16 * 1024 * 1024;

String? _localAgentId(AcpTransportKind kind) => switch (kind) {
  AcpTransportKind.mcode => 'mcode',
  AcpTransportKind.dsh => 'dsh',
  AcpTransportKind.claude => 'claude',
  AcpTransportKind.codex => 'codex',
  _ => null,
};

/// Local agent on the same Mac: speak ACP over stdio instead of bouncing
/// through the bridge socket. LAN and remote targets keep the bridge path.
Future<AcpSpec?> localDirectAcpSpec(AcpSpec spec, String? target) async {
  if (!Platform.isMacOS) return null;
  final id = _localAgentId(spec.transport);
  if (id == null) return null;
  final uri = Uri.tryParse(target ?? spec.target);
  if (uri == null || !TransportSecurity.isLoopbackHost(uri.host)) {
    return null;
  }
  // A direct local process has no bridge to rewrite `session/new` into
  // `session/load` or `session/resume`. Keep existing sessions on the bridge
  // path instead of silently opening a new local session.
  final session = uri.queryParameters['session'];
  if (session != null && session.isNotEmpty) return null;
  return AcpSpec(
    transport: AcpTransportKind.local,
    target: id,
    cwd: uri.queryParameters['cwd'] ?? spec.cwd,
  );
}

/// One open ACP transport and the resources it owns.
///
/// Both the typed v1 client and the raw v2 client use this handle so local
/// process cleanup, WebSocket/HTTP shutdown and stderr capture stay identical.
class AcpTransportHandle {
  AcpTransportHandle._({
    required this.stream,
    required this.workspace,
    Process? process,
    StreamSubscription<String>? stderrSub,
  }) {
    _process = process;
    _stderrSub = stderrSub;
  }

  final AcpStream stream;
  final String workspace;
  late final Process? _process;
  late final StreamSubscription<String>? _stderrSub;
  bool _closed = false;

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _stderrSub?.cancel();
    try {
      await stream.writable.close();
    } on Object {
      // The peer may already have closed its side.
    }
    final process = _process;
    process?.kill();
    if (process != null) {
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 500), () {
          try {
            process.kill(ProcessSignal.sigkill);
          } on Object {
            // Already gone.
          }
        }),
      );
    }
  }
}

/// Opens the transport selected by [spec] without sending `initialize`.
///
/// [standIn] is used by tests. [onStderr] receives local agent diagnostics; the
/// caller owns redaction before showing them to a user.
Future<AcpTransportHandle> openAcpTransport(
  AcpSpec spec,
  String? target, {
  AcpStream Function(AcpSpec spec, String? target)? standIn,
  void Function(String)? onStderr,
}) async {
  final headers = await BridgeCredentials.headersFor(
    target ?? spec.target,
    bridge: BridgeAgent.forTransport(spec.transport) != null,
  );
  final uri = Uri.tryParse(target ?? spec.target);
  final workspace =
      spec.cwd ??
      uri?.queryParameters['cwd'] ??
      Platform.environment['HOME'] ??
      Directory.current.path;
  if (standIn != null) {
    return AcpTransportHandle._(
      stream: standIn(spec, target),
      workspace: workspace,
    );
  }

  switch (spec.transport) {
    case AcpTransportKind.local:
      final resolved = await LocalAgents.resolveLocal(
        spec.target,
        spec.args,
        cwd: spec.cwd,
      );
      if (resolved == null) {
        throw StateError('Local agent not found: ${spec.target}');
      }
      final (executable, args) = resolved;
      final process = await Process.start(
        executable,
        args,
        workingDirectory: workspace,
        environment: {
          ...await LocalAgents.processEnvironment(),
          'AGENT_SHELL_BRIDGE_CHILD': '1',
          'STEP_AGENT_SHELL_CHILD': '1',
        },
      );
      final stderrSub = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .listen((chunk) => onStderr?.call(chunk), onError: (_) {});
      return AcpTransportHandle._(
        stream: ndJsonStream(process.stdout, process.stdin),
        workspace: workspace,
        process: process,
        stderrSub: stderrSub,
      );
    case AcpTransportKind.websocket:
    case AcpTransportKind.zcode:
    case AcpTransportKind.mcode:
    case AcpTransportKind.dsh:
    case AcpTransportKind.claude:
    case AcpTransportKind.codex:
      return AcpTransportHandle._(
        stream: createWebSocketStream(
          target ?? spec.target,
          options: WebSocketStreamOptions(
            maxMessageBytes: _maxTransportFrameBytes,
            headers: headers.isEmpty ? null : headers,
          ),
        ),
        workspace: workspace,
      );
    case AcpTransportKind.http:
      return AcpTransportHandle._(
        stream: createHttpStream(
          spec.target,
          options: HttpStreamOptions(
            headers: headers,
            maxMessageBytes: _maxTransportFrameBytes,
          ),
        ),
        workspace: workspace,
      );
    case AcpTransportKind.step:
      throw StateError('StepCode does not use ACP.');
  }
}
