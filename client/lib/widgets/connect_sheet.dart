import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../services/bridge_agents.dart';
import '../ui/app_widgets.dart';
import 'connect_tile.dart';

enum ConnectChoice {
  zcode,
  step,
  mcode,
  dsh,
  claude,
  codex,
  web,
  remoteAcp,
  localAcp,
}

/// The single entry point for adding anything to Agent Shell.
///
/// Named agents are generated from [BridgeAgent.all]; the generic Web/ACP
/// transports sit below a divider. Keeping the list data-driven is why adding
/// a new agent only needs a catalog entry, not another hand-written tile.
Future<ConnectChoice?> showConnectSheet(BuildContext context) {
  final s = AppStrings.current;
  return showModalBottomSheet<ConnectChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final theme = Theme.of(context);
      final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.t('home.addAgent'),
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        s.t('home.connectAgentHint'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                for (final agent in BridgeAgent.all)
                  ConnectTile(
                    asset: agent.iconAsset,
                    icon: _fallbackIcon(agent),
                    color: colorFromHex(agent.accentHex),
                    title: agent.displayName,
                    subtitle: s.t(agent.subtitleKey),
                    onTap: () => Navigator.pop(context, _choiceFor(agent)),
                  ),
                const Divider(height: 18),
                ConnectTile(
                  icon: Icons.public_rounded,
                  color: const Color(0xFF4F46E5),
                  title: s.t('home.menuWeb'),
                  subtitle: s.t('home.addWebScanHint'),
                  onTap: () => Navigator.pop(context, ConnectChoice.web),
                ),
                ConnectTile(
                  icon: Icons.cloud_outlined,
                  color: const Color(0xFF7C3AED),
                  title: s.t('home.menuAcpRemote'),
                  subtitle: s.t('home.addAcpRemoteHint'),
                  onTap: () => Navigator.pop(context, ConnectChoice.remoteAcp),
                ),
                ConnectTile(
                  icon: Icons.computer_rounded,
                  color: const Color(0xFF0284C7),
                  title: s.t('home.menuAcpLocal'),
                  subtitle: s.t('home.addAcpLocalHint'),
                  onTap: () => Navigator.pop(context, ConnectChoice.localAcp),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

ConnectChoice _choiceFor(BridgeAgent agent) => switch (agent.id) {
  'zcode' => ConnectChoice.zcode,
  'step' => ConnectChoice.step,
  'mcode' => ConnectChoice.mcode,
  'dsh' => ConnectChoice.dsh,
  'claude' => ConnectChoice.claude,
  'codex' => ConnectChoice.codex,
  _ => ConnectChoice.web,
};

IconData _fallbackIcon(BridgeAgent agent) => switch (agent.id) {
  'zcode' => Icons.code_rounded,
  'step' => Icons.bolt_rounded,
  'mcode' => Icons.terminal_rounded,
  'dsh' => Icons.hub_outlined,
  'claude' => Icons.auto_awesome_rounded,
  'codex' => Icons.hexagon_outlined,
  _ => Icons.smart_toy_outlined,
};
