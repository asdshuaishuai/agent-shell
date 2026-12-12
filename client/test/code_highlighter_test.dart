import 'package:agent_shell_mvp/workbench/views/code_highlighter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_test/flutter_test.dart';

/// How code is highlighted: a file by the end of its name, as lines, and in
/// the colours of the theme around it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a file is highlighted by the end of its name', () {
    expect(codeLanguageOf('client/lib/main.dart'), 'dart');
    expect(codeLanguageOf('a/b/component.tsx'), 'typescript');
    expect(codeLanguageOf('hub.mjs'), 'javascript');
    expect(codeLanguageOf('pubspec.yaml'), 'yaml');
    expect(codeLanguageOf('Dockerfile'), 'dockerfile');
    expect(codeLanguageOf('notes'), isNull);
    expect(codeLanguageOf('folder.with.dot/notes'), isNull);
  });

  test('a whole file becomes its lines, each coloured as it was', () {
    final lines = highlightLines(
      'class A {\n  // hi\n  int x = 1;\n}\n',
      'dart',
      githubTheme,
    );
    expect(
      lines,
      hasLength(4),
      reason: 'the break that ends the last line is no line',
    );
    expect(lines[2].map((span) => span.text).join(), '  int x = 1;');
    // The comment is one colour, all the way through the line.
    expect(lines[1].map((span) => span.text).join(), '  // hi');
    expect(
      lines[1].any((span) => span.style?.fontStyle == FontStyle.italic),
      isTrue,
    );
    // A keyword is told by its weight, and the text around it by nothing.
    final keyword = lines[0].firstWhere((span) => span.text == 'class');
    expect(keyword.style?.fontWeight, FontWeight.bold);
    expect(lines[0].first.text, isEmpty, reason: 'the line starts as it is');
  });

  test('what has no language to go by, or is too large, is given as it is', () {
    final plain = highlightLines('a\nb\nc', null, githubTheme);
    expect(plain, hasLength(3));
    expect(plain.map((line) => line.single.text), ['a', 'b', 'c']);
    expect(plain.first.single.style, isNull);

    final empty = highlightLines('', 'dart', githubTheme);
    expect(empty, isEmpty);

    final large = highlightLines('x' * 200001, 'dart', githubTheme);
    expect(large, hasLength(1));
  });

  testWidgets('code takes the colours of the theme around it', (tester) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.light),
        home: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );
    final highlighter = CodeHighlighter(githubTheme);
    expect(codeThemeOf(captured), same(githubTheme));
    expect(highlighter.around(captured), same(highlighter));

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Builder(
          builder: (context) {
            captured = context;
            return const SizedBox();
          },
        ),
      ),
    );
    // The theme changes over from the one to the other.
    await tester.pumpAndSettle();
    expect(codeThemeOf(captured), same(darkCodeTheme));
    final inDark = highlighter.around(captured);
    expect(inDark, isNot(same(highlighter)));
    expect(inDark.theme, same(darkCodeTheme));
    expect(
      highlighter.around(captured),
      same(inDark),
      reason: 'one for the dark, kept',
    );
    // The dark colours put nothing of their own behind the code.
    expect(
      inDark.theme.values.any((style) => style.backgroundColor != null),
      isFalse,
    );
  });
}
