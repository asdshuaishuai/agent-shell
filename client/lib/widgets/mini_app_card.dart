import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../services/bridge_agents.dart';
import '../services/icon_resolver.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';

/// A persisted mini app in the home list: icon, name, transport and actions.
class MiniAppCard extends StatelessWidget {
  const MiniAppCard({
    super.key,
    required this.app,
    required this.onTap,
    required this.onLongPress,
    required this.onRename,
    required this.onDelete,
    this.onNewTask,
  });

  final MiniApp app;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  /// Starts a task in a workspace the user picks; null for an app that is
  /// not an agent.
  final VoidCallback? onNewTask;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final transport = _transport(app);
    return SurfaceCard(
      onTap: onTap,
      onLongPress: onLongPress,
      padding: const EdgeInsets.all(13),
      child: Row(
        children: [
          AppAvatar(
            name: app.name,
            accent: app.accentHex,
            size: 48,
            iconPath: IconResolver.pathFor(app.iconFile),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(transport.$1, size: 13, color: transport.$3),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        subtitle(app),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            tooltip: AppStrings.current.t('common.more'),
            icon: Icon(
              Icons.more_horiz_rounded,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
            onSelected: (value) {
              switch (value) {
                case 'open':
                  onTap();
                case 'newTask':
                  onNewTask!();
                case 'rename':
                  onRename();
                case 'delete':
                  onDelete();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'open',
                child: Text(AppStrings.current.t('common.open')),
              ),
              if (onNewTask != null)
                PopupMenuItem(
                  value: 'newTask',
                  child: Text(AppStrings.current.t('home.newTaskIn')),
                ),
              PopupMenuItem(
                value: 'rename',
                child: Text(AppStrings.current.t('common.rename')),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Text(AppStrings.current.t('common.remove')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static (IconData, String, Color) _transport(MiniApp app) {
    if (app.kind == MiniAppKind.acp) {
      final spec = app.acp;
      if (spec?.transport == AcpTransportKind.local) {
        return (Icons.terminal_rounded, 'LOCAL', AppColors.amber);
      }
      if (spec?.transport == AcpTransportKind.step) {
        return (Icons.bolt_rounded, 'STEP SDK', AppColors.amber);
      }
      return (Icons.cloud_outlined, 'AGENT', AppColors.amber);
    }
    final web = app.web;
    if (web?.transport == WebTransportKind.tether) {
      return (Icons.hub_outlined, 'TETHER', AppColors.teal);
    }
    return (Icons.language_rounded, 'WEB', AppColors.cyan);
  }

  static String subtitle(MiniApp app) {
    if (app.kind == MiniAppKind.acp) {
      final spec = app.acp;
      if (spec == null) return 'Agent';
      if (spec.transport == AcpTransportKind.local) {
        return AppStrings.current.t('home.menuAcpLocal');
      }
      if (BridgeAgent.forTransport(spec.transport) != null ||
          spec.transport == AcpTransportKind.websocket ||
          spec.transport == AcpTransportKind.http) {
        return _host(spec.target);
      }
      return 'Agent';
    }
    final web = app.web;
    if (web == null) return AppStrings.current.t('home.webDefaultName');
    return switch (web.transport) {
      WebTransportKind.direct => _host(web.url ?? ''),
      WebTransportKind.tether => AppStrings.current.t('home.tetherRemoteWeb'),
    };
  }

  static String _host(String value) {
    final uri = Uri.tryParse(value);
    return uri?.host.isNotEmpty == true ? uri!.host : value;
  }
}
