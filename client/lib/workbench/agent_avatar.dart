import 'package:flutter/material.dart';

import '../models/mini_app.dart';
import '../services/bridge_agents.dart';
import '../services/icon_resolver.dart';
import '../ui/app_widgets.dart';

/// An agent as a picture: what its bridge served, else the icon bundled
/// with the app, else its initial.
class AgentAvatar extends StatelessWidget {
  const AgentAvatar({super.key, required this.agent, this.size = 32});

  final MiniApp agent;
  final double size;

  @override
  Widget build(BuildContext context) {
    return AppAvatar(
      name: agent.name,
      accent: agent.accentHex,
      size: size,
      iconPath: IconResolver.pathFor(agent.iconFile),
      iconAsset: BridgeAgent.forTransport(agent.acp?.transport)?.iconAsset,
    );
  }
}
