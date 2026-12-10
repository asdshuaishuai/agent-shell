import 'package:agent_shell_mvp/widgets/diff_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('diff renders removed and added lines separately', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DiffView(
            path: 'lib/main.dart',
            oldText: 'home: const HomePage(),',
            newText: 'home: const AgentShellHome(),',
          ),
        ),
      ),
    );
    await tester.pump();

    final selectable = tester.widget<SelectableText>(
      find.byType(SelectableText),
    );
    final text = selectable.textSpan?.toPlainText() ?? '';
    expect(text, contains('- home: const HomePage(),'));
    expect(text, contains('+ home: const AgentShellHome(),'));
  });

  testWidgets('diff keeps unchanged context lines', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DiffView(
            path: 'lib/a.dart',
            oldText: 'one\ntwo\nthree',
            newText: 'one\nTWO\nthree',
          ),
        ),
      ),
    );
    await tester.pump();

    final text =
        tester
            .widget<SelectableText>(find.byType(SelectableText))
            .textSpan
            ?.toPlainText() ??
        '';
    expect(text, contains('  one'));
    expect(text, contains('- two'));
    expect(text, contains('+ TWO'));
    expect(text, contains('  three'));
  });
}
