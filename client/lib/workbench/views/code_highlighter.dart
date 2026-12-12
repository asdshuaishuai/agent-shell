import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlight/highlight.dart' as hl;

/// The colours of code in a dark theme: Atom's, on the workbench's own
/// background rather than the one it brings with it.
final darkCodeTheme = Map<String, TextStyle>.unmodifiable({
  for (final MapEntry(key: name, value: style) in atomOneDarkTheme.entries)
    if (name != 'root') name: style,
});

/// The colours code is highlighted in, as the theme around [context] asks:
/// GitHub's in a light one, Atom's in a dark one.
Map<String, TextStyle> codeThemeOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? darkCodeTheme
    : githubTheme;

/// Highlights the code of the workbench and keeps what it highlighted
/// recently, so a reply that streams in does not tokenize the same text on
/// every frame.
class CodeHighlighter extends SyntaxHighlighter {
  CodeHighlighter(this.theme);

  final Map<String, TextStyle> theme;
  final Map<String, TextSpan> _cache = {};
  int _cacheChars = 0;

  CodeHighlighter? _inDark;

  /// This one where the theme around [context] is light, else the same work
  /// done in the colours of a dark one.
  CodeHighlighter around(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? (_inDark ??= CodeHighlighter(darkCodeTheme))
      : this;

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
            children: highlightedSpans(nodes, theme),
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
}

/// The nodes of highlighted code as spans, coloured as [theme] names them.
List<TextSpan> highlightedSpans(
  List<hl.Node> nodes,
  Map<String, TextStyle> theme,
) {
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
      spans.add(TextSpan(children: highlightedSpans(node.children!, theme)));
    }
  }
  return spans;
}

/// How the end of a file's name says to highlight it.
const codeLanguages = {
  'dart': 'dart',
  'js': 'javascript',
  'mjs': 'javascript',
  'cjs': 'javascript',
  'jsx': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'json': 'json',
  'jsonc': 'json',
  'yaml': 'yaml',
  'yml': 'yaml',
  'md': 'markdown',
  'markdown': 'markdown',
  'py': 'python',
  'go': 'go',
  'rs': 'rust',
  'java': 'java',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'swift': 'swift',
  'm': 'objectivec',
  'mm': 'objectivec',
  'c': 'c',
  'h': 'c',
  'cc': 'cpp',
  'cpp': 'cpp',
  'cxx': 'cpp',
  'hpp': 'cpp',
  'cs': 'cs',
  'rb': 'ruby',
  'php': 'php',
  'sh': 'bash',
  'bash': 'bash',
  'zsh': 'bash',
  'sql': 'sql',
  'html': 'xml',
  'htm': 'xml',
  'xml': 'xml',
  'plist': 'xml',
  'svg': 'xml',
  'css': 'css',
  'scss': 'scss',
  'less': 'less',
  'toml': 'ini',
  'ini': 'ini',
  'cfg': 'ini',
  'conf': 'ini',
  'properties': 'ini',
  'lua': 'lua',
  'r': 'r',
  'scala': 'scala',
  'gradle': 'groovy',
  'dockerfile': 'dockerfile',
  'makefile': 'makefile',
};

/// The language a file is highlighted as, by the end of its name; null when
/// there is no saying.
String? codeLanguageOf(String path) {
  final name = path.split('/').last.toLowerCase();
  return codeLanguages[name.contains('.') ? name.split('.').last : name];
}

/// A whole file highlighted once, line by line: each line is what to draw
/// after its number.
///
/// A file too large to be worth tokenizing, or one with no language to go
/// by, is given as it is.
List<List<TextSpan>> highlightLines(
  String source,
  String? language,
  Map<String, TextStyle> theme,
) {
  final nodes = language == null || source.length > 200000
      ? null
      : hl.highlight.parse(source, language: language).nodes;

  // One line is a list of runs; a run ends wherever it has a break.
  final lines = <List<TextSpan>>[[]];
  void emit(String text, TextStyle? style) {
    final pieces = text.split('\n');
    lines.last.add(TextSpan(text: pieces.first, style: style));
    for (final piece in pieces.skip(1)) {
      lines.add([TextSpan(text: piece, style: style)]);
    }
  }

  if (nodes == null) {
    emit(source, null);
  } else {
    void walk(List<hl.Node> nodes, TextStyle? inherited) {
      for (final node in nodes) {
        TextStyle? style = inherited;
        for (final className in (node.className ?? '').split(' ')) {
          final candidate = theme[className];
          if (candidate != null) {
            style = style == null ? candidate : style.merge(candidate);
          }
        }
        if (node.value != null) {
          emit(node.value!, style);
        } else if (node.children != null) {
          walk(node.children!, style);
        }
      }
    }

    walk(nodes, null);
  }

  // The break that ends the last line is not a line of its own.
  if (lines.last.every((span) => (span.text ?? '').isEmpty)) {
    lines.removeLast();
  }
  return lines;
}
