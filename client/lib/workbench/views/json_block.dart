import 'dart:convert';

import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';

/// A tool's input or output as indented JSON, cut when it is too long to lay
/// out.
class JsonBlock extends StatelessWidget {
  const JsonBlock({super.key, required this.label, required this.value});

  final String label;
  final Object? value;

  /// What a text layer can lay out without a stall. A longer value is shown
  /// cut.
  static const _maxChars = 20000;

  /// A structure past this estimate is not formatted at all: encoding it
  /// would build a string the UI then throws away.
  static const _formatBudget = 1024 * 1024;

  @override
  Widget build(BuildContext context) {
    final shown = _displayText();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                shown.text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          if (shown.truncated) ...[
            const SizedBox(height: 4),
            Text(
              AppStrings.current.t('acp.valueTruncated'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ],
      ),
    );
  }

  ({String text, bool truncated}) _displayText() {
    final s = AppStrings.current;
    final value = this.value;
    if (value is String) return _cut(value);
    if (!_withinBudget(value)) {
      return (text: s.t('acp.valueTooLarge'), truncated: true);
    }
    try {
      return _cut(const JsonEncoder.withIndent('  ').convert(value));
    } on Object {
      // Not encodable after all: show what Dart makes of it.
      return _cut('$value');
    }
  }

  static ({String text, bool truncated}) _cut(String text) {
    if (text.length <= _maxChars) return (text: text, truncated: false);
    var end = _maxChars;
    // Never split a surrogate pair in half.
    if ((text.codeUnitAt(end - 1) & 0xFC00) == 0xD800) end--;
    return (text: text.substring(0, end), truncated: true);
  }

  /// Walks [value] until it is certainly within the budget, or past it.
  static bool _withinBudget(Object? value) {
    var budget = _formatBudget;
    bool walk(Object? node, int depth) {
      if (depth > 40) return false;
      switch (node) {
        case String text:
          budget -= text.length + 2;
        case Map map:
          budget -= 2 + map.length * 2;
          if (budget < 0) return false;
          for (final entry in map.entries) {
            if (!walk(entry.key, depth + 1) || !walk(entry.value, depth + 1)) {
              return false;
            }
          }
        case List list:
          budget -= 2 + list.length * 2;
          if (budget < 0) return false;
          for (final item in list) {
            if (!walk(item, depth + 1)) return false;
          }
        case null || num _ || bool _:
          budget -= 8;
        default:
          // Encoded through toJson or toString, whichever the encoder finds.
          budget -= 16;
      }
      return budget >= 0;
    }

    return walk(value, 0);
  }
}
