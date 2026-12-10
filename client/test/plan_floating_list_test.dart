import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/widgets/plan_floating_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
  });

  const plan = [
    AcpPlanEntry(
      content: 'Inspect the failing test',
      status: 'completed',
      priority: 'high',
    ),
    AcpPlanEntry(
      content: 'Patch the widget and rerun the suite',
      status: 'inProgress',
      priority: 'medium',
    ),
    AcpPlanEntry(
      content: 'Check the release build',
      status: 'pending',
      priority: 'low',
    ),
  ];

  Widget build({double width = 320, double scale = 1}) => MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: MediaQuery(
      data: MediaQueryData(
        size: Size(width, 640),
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: SizedBox(
          width: width,
          height: 640,
          child: Stack(children: const [PlanFloatingList(plan: plan)]),
        ),
      ),
    ),
  );

  testWidgets('plan pill opens a floating list at 320pt', (tester) async {
    await tester.pumpWidget(build());
    await tester.pumpAndSettle();

    expect(find.text('Plan'), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);
    expect(find.text('Inspect the failing test'), findsNothing);

    await tester.tap(find.text('Plan'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Inspect the failing test'), findsOneWidget);
    expect(find.text('Patch the widget and rerun the suite'), findsOneWidget);
  });

  testWidgets('plan pill and panel survive 2x text', (tester) async {
    await tester.pumpWidget(build(scale: 2));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Plan'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Inspect the failing test'), findsOneWidget);
  });

  testWidgets('plan panel stays inside a wide chat column', (tester) async {
    await tester.pumpWidget(build(width: 900));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Plan'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('1 of 3 done'), findsOneWidget);
  });
}
