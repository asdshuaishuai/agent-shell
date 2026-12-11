import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/subagent.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/widgets/subagent_detail.dart';
import 'package:agent_shell_mvp/widgets/subagent_rail.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
  });

  const subagents = [
    SubagentInfo(
      id: 'a',
      title: 'Audit the auth flow',
      status: SubagentStatus.running,
      prompt: 'Read the auth module and report risks',
      agentType: 'explore',
      model: 'haiku',
    ),
    SubagentInfo(
      id: 'b',
      title: 'Review the patch',
      status: SubagentStatus.completed,
      output: 'No critical issues found.',
    ),
    SubagentInfo(
      id: 'c',
      title: 'Run the integration tests',
      status: SubagentStatus.failed,
    ),
  ];

  testWidgets('compact rail fits 320pt at 2x and reports selection', (
    tester,
  ) async {
    SubagentInfo? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: SubagentRail(
                subagents: subagents,
                compact: true,
                onSelect: (value) => selected = value,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(Tooltip), findsNWidgets(3));

    await tester.tap(find.byType(Tooltip).first);
    expect(selected?.id, 'a');
  });

  testWidgets('wide rail shows subagent titles', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SubagentRail(subagents: subagents, onSelect: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Audit the auth flow'), findsOneWidget);
    expect(find.text('Review the patch'), findsOneWidget);
  });

  final many = [
    for (var i = 1; i <= 6; i++)
      SubagentInfo(
        id: 's$i',
        title: 'Subagent $i',
        status: SubagentStatus.running,
      ),
  ];

  testWidgets('the "+N" chip on phones asks for the subagents left out', (
    tester,
  ) async {
    var asked = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SubagentRail(
              subagents: many,
              compact: true,
              onSelect: (_) {},
              onShowAll: () => asked++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('+2'), findsOneWidget);
    expect(find.byTooltip('Show all subagents (2)'), findsOneWidget);

    await tester.tap(find.text('+2'));
    await tester.pumpAndSettle();
    expect(asked, 1);
    // The same 44pt target as the subagent circles above it.
    final ink = find.ancestor(
      of: find.text('+2'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(ink.first), const Size(44, 44));
  });

  testWidgets('the "+N" chip on wide layouts asks for the rest too', (
    tester,
  ) async {
    var asked = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SubagentRail(
              subagents: many,
              onSelect: (_) {},
              onShowAll: () => asked++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('+3'), findsOneWidget);
    await tester.tap(find.text('+3'));
    await tester.pumpAndSettle();
    expect(asked, 1);
  });

  testWidgets('the "+N" chip stays inside its circle at 2x text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 640),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: SubagentRail(
                subagents: many,
                compact: true,
                onSelect: (_) {},
                onShowAll: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final ink = find.ancestor(
      of: find.text('+2'),
      matching: find.byType(InkWell),
    );
    expect(tester.getSize(ink.first).width, lessThanOrEqualTo(44));
  });

  testWidgets('subagent list names every subagent and opens details', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showSubagentList(context, many),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Subagents'), findsOneWidget);
    for (final subagent in many) {
      expect(find.text(subagent.title), findsOneWidget);
    }

    await tester.tap(find.text('Subagent 6'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Subagent details'), findsOneWidget);
  });

  testWidgets('detail window shows prompt and result', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showSubagentDetails(context, subagents.first),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Subagent details'), findsOneWidget);
    expect(find.text('PROMPT'), findsOneWidget);
    expect(find.textContaining('Read the auth module'), findsWidgets);
  });
}
