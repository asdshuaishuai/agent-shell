import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../services/acp_session.dart' show formatTokenCount;
import '../ui/adaptive_input.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';

/// Context-window and session-token summary for the current Agent. Phones
/// get a bottom sheet; tablets and desktop get a dialog in the middle of the
/// window, above the pill that opened it.
Future<void> showUsageSheet(
  BuildContext context, {
  required int contextUsed,
  required int contextSize,
  required int inputTokens,
  required int outputTokens,
  required int totalTokens,
  int cachedReadTokens = 0,
  int cachedWriteTokens = 0,
  int thoughtTokens = 0,
}) {
  final s = AppStrings.current;

  Widget content(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          const Icon(Icons.data_usage_rounded, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s.t('usage.title'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          IconButton(
            tooltip: s.t('common.close'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
      const SizedBox(height: 8),
      ContextUsageCard(used: contextUsed, size: contextSize),
      if (totalTokens > 0 ||
          inputTokens > 0 ||
          outputTokens > 0 ||
          cachedReadTokens > 0 ||
          cachedWriteTokens > 0 ||
          thoughtTokens > 0) ...[
        const SizedBox(height: 16),
        SessionTokens(
          input: inputTokens,
          output: outputTokens,
          total: totalTokens,
          cachedRead: cachedReadTokens,
          cachedWrite: cachedWriteTokens,
          thought: thoughtTokens,
        ),
      ],
      const SizedBox(height: 14),
      Text(
        s.t('usage.note'),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
          height: 1.4,
        ),
      ),
    ],
  );

  if (useInputSheet(context)) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: content(sheetContext),
            ),
          ),
        ),
      ),
    );
  }

  return showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      // A dialog is as wide as its content wants to be; without a ceiling a
      // wide window would stretch the summary across all of it.
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 520),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 12, 24),
        child: content(dialogContext),
      ),
    ),
  );
}

/// How full the agent's context window is, and what is left of it.
class ContextUsageCard extends StatelessWidget {
  const ContextUsageCard({super.key, required this.used, required this.size});

  final int used;
  final int size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final hasData = size > 0;
    final remaining = (size - used).clamp(0, size);
    final progress = hasData ? (used / size).clamp(0.0, 1.0) : 0.0;
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.memory_rounded,
                size: 17,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  s.t('usage.context'),
                  style: theme.textTheme.labelMedium,
                ),
              ),
              if (hasData)
                StatusPill(
                  label: '${(progress * 100).toStringAsFixed(0)}%',
                  color: progress > 0.8 ? AppColors.amber : AppColors.teal,
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (hasData) ...[
            Text(
              formatTokenCount(remaining),
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              s.t('usage.remaining'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: theme.colorScheme.outline.withValues(
                  alpha: 0.25,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.t(
                'usage.usedOf',
                args: {
                  'used': formatTokenCount(used),
                  'size': formatTokenCount(size),
                },
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ] else
            Text(
              s.t('usage.unknown'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
        ],
      ),
    );
  }
}

/// What the turn so far has used, token by token.
class SessionTokens extends StatelessWidget {
  const SessionTokens({
    super.key,
    required this.input,
    required this.output,
    required this.total,
    required this.cachedRead,
    required this.cachedWrite,
    required this.thought,
  });

  final int input;
  final int output;
  final int total;
  final int cachedRead;
  final int cachedWrite;
  final int thought;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final rows = <(String, int)>[
      (s.t('usage.total'), total),
      (s.t('usage.input'), input),
      (s.t('usage.output'), output),
      if (cachedRead > 0) (s.t('usage.cachedRead'), cachedRead),
      if (cachedWrite > 0) (s.t('usage.cachedWrite'), cachedWrite),
      if (thought > 0) (s.t('usage.thought'), thought),
    ];
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(s.t('usage.session'), style: theme.textTheme.labelMedium),
          const SizedBox(height: 10),
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      row.$1,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.6,
                        ),
                      ),
                    ),
                  ),
                  Text(
                    formatTokenCount(row.$2),
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
