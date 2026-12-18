import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../services/acp_domain_events.dart';
import '../ui/design_tokens.dart';

/// A v2 structured diff: authoritative file operations plus optional patch
/// text. Unlike a v1 diff it stays useful when the agent sends no patch.
class StructuredDiffView extends StatelessWidget {
  const StructuredDiffView({super.key, required this.diff});

  final AcpDomainDiff diff;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final changes = diff.changes ?? const <Map<String, dynamic>>[];
    final patch = diff.patch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final change in changes)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _operationColor(
                      context,
                      change['operation'],
                    ).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    _operationLabel(change['operation']),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _operationColor(context, change['operation']),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _changePath(change),
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (patch != null && patch.isNotEmpty) ...[
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(AppRadii.tile),
              border: Border.all(
                color: theme.colorScheme.outline.withValues(alpha: 0.45),
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                patch,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
        ],
      ],
    );
  }

  static String _operationLabel(Object? operation) {
    final s = AppStrings.current;
    return switch (operation) {
      'add' => s.t('acp.diffAdd'),
      'delete' => s.t('acp.diffDelete'),
      'modify' => s.t('acp.diffModify'),
      'move' => s.t('acp.diffMove'),
      'copy' => s.t('acp.diffCopy'),
      _ => s.t('acp.diffChange'),
    };
  }

  static Color _operationColor(BuildContext context, Object? operation) =>
      switch (operation) {
        'add' => Colors.green,
        'delete' => Theme.of(context).colorScheme.error,
        _ => Theme.of(context).colorScheme.primary,
      };

  static String _changePath(Map<String, dynamic> change) {
    final path = change['path'];
    final oldPath = change['oldPath'];
    if (oldPath is String && path is String && oldPath != path) {
      return '$oldPath → $path';
    }
    return path is String ? path : '';
  }
}
