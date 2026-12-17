import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../ui/app_theme.dart';
import '../ui/design_tokens.dart';

/// Before/after panes for a changed file.
///
/// The unified view is better for small edits; this view is for reading the
/// complete old and new text side by side without reconstructing it from the
/// diff. Each pane scrolls independently.
class SplitDiffView extends StatelessWidget {
  const SplitDiffView({
    super.key,
    required this.oldText,
    required this.newText,
    this.maxLines = 500,
  });

  final String? oldText;
  final String newText;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return Container(
      height: 280,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: theme.brightness == Brightness.dark ? 0.22 : 0.28,
        ),
        borderRadius: BorderRadius.circular(AppRadii.tile),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.35),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _Pane(
              label: s.t('workspace.before'),
              text: oldText?.isNotEmpty == true
                  ? oldText!
                  : s.t('workspace.emptyFile'),
              color: theme.colorScheme.error,
              maxLines: maxLines,
            ),
          ),
          VerticalDivider(
            width: 1,
            color: theme.colorScheme.outline.withValues(alpha: 0.35),
          ),
          Expanded(
            child: _Pane(
              label: s.t('workspace.after'),
              text: newText.isNotEmpty ? newText : s.t('workspace.emptyFile'),
              color: AppColors.teal,
              maxLines: maxLines,
            ),
          ),
        ],
      ),
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane({
    required this.label,
    required this.text,
    required this.color,
    required this.maxLines,
  });

  final String label;
  final String text;
  final Color color;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = text.split('\n');
    final capped = lines.length > maxLines ? lines.take(maxLines) : lines;
    final numbered = <String>[];
    var index = 0;
    for (final line in capped) {
      index += 1;
      numbered.add('${index.toString().padLeft(3)}  $line');
    }
    if (lines.length > maxLines) {
      numbered.add('… ${lines.length - maxLines} more lines');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 6),
          child: Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        Divider(
          height: 1,
          color: theme.colorScheme.outline.withValues(alpha: 0.25),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                numbered.join('\n'),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  height: 1.45,
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.82),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
