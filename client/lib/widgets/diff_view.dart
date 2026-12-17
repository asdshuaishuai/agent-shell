import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ui/design_tokens.dart';

/// Renders a code diff as clear `-` / `+` lines instead of interleaving the
/// old and new fragments (which becomes unreadable in a narrow workspace pane).
class DiffView extends StatefulWidget {
  const DiffView({
    super.key,
    required this.path,
    required this.newText,
    this.oldText,
    this.showPath = true,
  });

  final String path;
  final String? oldText;
  final String newText;
  final bool showPath;

  @override
  State<DiffView> createState() => _DiffViewState();
}

class _DiffViewState extends State<DiffView> {
  final ScrollController _scroll = ScrollController();
  late List<_DiffLine> _lines;

  @override
  void initState() {
    super.initState();
    _lines = _computeLines();
  }

  @override
  void didUpdateWidget(covariant DiffView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.oldText != widget.oldText ||
        oldWidget.newText != widget.newText) {
      _lines = _computeLines();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<_DiffLine> _computeLines() {
    final oldLines = (widget.oldText ?? '').split('\n');
    final newLines = widget.newText.split('\n');
    // A full LCS table is fine for ordinary tool diffs; for very large files
    // fall back to a compact single-line summary rather than freezing the UI.
    if (oldLines.length > 300 || newLines.length > 300) {
      return _fallbackLines(oldLines, newLines);
    }

    final rows = oldLines.length;
    final cols = newLines.length;
    final table = List.generate(
      rows + 1,
      (_) => List<int>.filled(cols + 1, 0),
      growable: false,
    );
    for (var i = rows - 1; i >= 0; i--) {
      for (var j = cols - 1; j >= 0; j--) {
        table[i][j] = oldLines[i] == newLines[j]
            ? table[i + 1][j + 1] + 1
            : math.max(table[i + 1][j], table[i][j + 1]);
      }
    }

    final result = <_DiffLine>[];
    var i = 0;
    var j = 0;
    while (i < rows && j < cols) {
      if (oldLines[i] == newLines[j]) {
        result.add(_DiffLine.context(newLines[j]));
        i++;
        j++;
      } else if (table[i + 1][j] >= table[i][j + 1]) {
        result.add(_DiffLine.removed(oldLines[i]));
        i++;
      } else {
        result.add(_DiffLine.added(newLines[j]));
        j++;
      }
    }
    while (i < rows) {
      result.add(_DiffLine.removed(oldLines[i++]));
    }
    while (j < cols) {
      result.add(_DiffLine.added(newLines[j++]));
    }
    return result;
  }

  List<_DiffLine> _fallbackLines(List<String> oldLines, List<String> newLines) {
    // Keep the UI responsive on pathological diffs: show the new file and a
    // one-line summary of what was replaced.
    final result = <_DiffLine>[
      _DiffLine.context('--- ${oldLines.length} lines'),
      _DiffLine.context('+++ ${newLines.length} lines'),
    ];
    final limit = math.min(newLines.length, 80);
    for (var i = 0; i < limit; i++) {
      result.add(_DiffLine.added(newLines[i]));
    }
    if (newLines.length > limit) {
      result.add(_DiffLine.context('… ${newLines.length - limit} more lines'));
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final addedColor = dark ? const Color(0xFF8BE0B9) : Colors.green.shade800;
    final removedColor = dark ? const Color(0xFFFF9E9E) : Colors.red.shade800;

    final spans = <TextSpan>[];
    for (final line in _lines) {
      final color = switch (line.kind) {
        _DiffKind.added => addedColor,
        _DiffKind.removed => removedColor,
        _DiffKind.context => theme.colorScheme.onSurface.withValues(
          alpha: 0.62,
        ),
      };
      final background = switch (line.kind) {
        _DiffKind.added => Colors.green.withValues(alpha: dark ? 0.14 : 0.10),
        _DiffKind.removed => Colors.red.withValues(alpha: dark ? 0.14 : 0.10),
        _DiffKind.context => Colors.transparent,
      };
      spans.add(
        TextSpan(
          text: '${line.prefix}${line.text}\n',
          style: TextStyle(color: color, backgroundColor: background),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showPath) ...[
          Text(
            widget.path,
            style: theme.textTheme.labelMedium?.copyWith(
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 4),
        ],
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: dark ? 0.72 : 1,
            ),
            borderRadius: BorderRadius.circular(AppRadii.tile),
            border: Border.all(
              color: theme.colorScheme.outline.withValues(alpha: 0.45),
            ),
          ),
          child: Scrollbar(
            controller: _scroll,
            thumbVisibility:
                theme.platform == TargetPlatform.macOS ||
                theme.platform == TargetPlatform.windows ||
                theme.platform == TargetPlatform.linux,
            child: SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              child: SelectableText.rich(
                TextSpan(
                  children: spans,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

enum _DiffKind { context, added, removed }

class _DiffLine {
  const _DiffLine(this.kind, this.prefix, this.text);

  factory _DiffLine.context(String text) =>
      _DiffLine(_DiffKind.context, '  ', text);

  factory _DiffLine.added(String text) =>
      _DiffLine(_DiffKind.added, '+ ', text);

  factory _DiffLine.removed(String text) =>
      _DiffLine(_DiffKind.removed, '- ', text);

  final _DiffKind kind;
  final String prefix;
  final String text;
}
