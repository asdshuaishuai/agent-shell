import 'package:acp_dart/acp_dart.dart' show AcpStream;

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import 'acp_session.dart';
import 'acp_transport.dart';
import 'acp_v2_session.dart';

/// Opens an ACP session using the newest protocol the agent supports.
///
/// The client always offers v2 first. An agent that selects v1 is reopened
/// through the existing typed v1 client, so v1 behavior and settings remain on
/// the established code path. A v1 agent that rejects the v2-shaped initialize
/// request also falls back; an explicitly unsupported negotiated major version
/// is never hidden.
Future<AgentSession> connectAcpSessionAuto(
  MiniApp app, {
  String? target,
  bool preferLocal = false,
  bool replayHistory = true,
  AcpStream Function(AcpSpec spec, String? target)? debugStreamFactory,
}) async {
  final spec = app.acp;
  if (spec == null) {
    throw FormatException(AppStrings.current.t('acp.errorMissingConfig'));
  }
  final preferDsh = spec.transport == AcpTransportKind.dsh;

  if (preferLocal) {
    final direct = await localDirectAcpSpec(spec, target);
    if (direct != null) {
      try {
        final v2 = await _probeV2(
          direct,
          target: target,
          preferDshAccount: preferDsh,
          replayHistory: replayHistory,
          debugStreamFactory: debugStreamFactory,
        );
        if (v2 != null) return v2;
        return await AcpSession.connect(
          app,
          target: target,
          preferLocal: true,
          debugStreamFactory: debugStreamFactory,
        );
      } on AcpException {
        rethrow;
      } on Object {
        // The local CLI may be present but broken; fall back to the loopback
        // bridge on the same machine, matching the v1 connection behavior.
      }
    }
  }

  final v2 = await _probeV2(
    spec,
    target: target,
    preferDshAccount: preferDsh,
    replayHistory: replayHistory,
    debugStreamFactory: debugStreamFactory,
  );
  if (v2 != null) return v2;
  return await AcpSession.connect(
    app,
    target: target,
    debugStreamFactory: debugStreamFactory,
  );
}

Future<AcpV2Session?> _probeV2(
  AcpSpec spec, {
  required String? target,
  required bool preferDshAccount,
  required bool replayHistory,
  required AcpStream Function(AcpSpec spec, String? target)? debugStreamFactory,
}) async {
  try {
    return await AcpV2Session.tryConnect(
      spec,
      target: target,
      preferDshAccount: preferDshAccount,
      replayHistory: replayHistory,
      debugStreamFactory: debugStreamFactory,
    );
  } on AcpException {
    // The agent negotiated a major version this client explicitly rejects.
    rethrow;
  } on Object {
    // A v1 agent may reject the v2 initialize shape instead of answering with
    // protocolVersion 1. Let the established v1 client make the real attempt.
    return null;
  }
}
