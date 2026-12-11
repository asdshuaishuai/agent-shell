import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlight/highlight.dart' as hl;

/// Highlights the code blocks of the transcript and keeps what it highlighted
/// recently, so a reply that streams in does not tokenize the same text on
/// every frame.
class CodeHighlighter extends SyntaxHighlighter {
  CodeHighlighter(this.theme);

  final Map<String, TextStyle> theme;
  final Map<String, TextSpan> _cache = {};
  int _cacheChars = 0;

  @override
  TextSpan format(String source) {
    if (source.length > 20000) {
      // A huge tool dump is not worth auto-detecting and tokenizing on every
      // rebuild; show it as plain monospace text.
      return TextSpan(
        text: source,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
      );
    }
    final cached = _cache[source];
    if (cached != null) return cached;
    final result = hl.highlight.parse(source, autoDetection: true);
    final nodes = result.nodes;
    final span = nodes == null
        ? TextSpan(text: source)
        : TextSpan(
            children: _convert(nodes),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          );
    _cache[source] = span;
    _cacheChars += source.length;
    while (_cache.length > 64 || _cacheChars > 200000) {
      final oldest = _cache.keys.first;
      _cacheChars -= oldest.length;
      _cache.remove(oldest);
    }
    return span;
  }

  List<TextSpan> _convert(List<hl.Node> nodes) {
    final spans = <TextSpan>[];
    for (final node in nodes) {
      if (node.value != null) {
        final classes = (node.className ?? '')
            .split(' ')
            .where((value) => value.isNotEmpty);
        TextStyle? style;
        for (final className in classes) {
          final candidate = theme[className];
          if (candidate != null) {
            style = style == null ? candidate : style.merge(candidate);
          }
        }
        spans.add(TextSpan(text: node.value, style: style));
      } else if (node.children != null) {
        spans.add(TextSpan(children: _convert(node.children!)));
      }
    }
    return spans;
  }
}
