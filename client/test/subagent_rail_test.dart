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
