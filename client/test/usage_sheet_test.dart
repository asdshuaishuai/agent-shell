import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/widgets/usage_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
  });

  Widget build({double scale = 1, bool hasContext = true}) => MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(320, 640),
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showUsageSheet(
                context,
                contextUsed: hasContext ? 25900 : 0,
                contextSize: hasContext ? 400000 : 0,
                inputTokens: 18000,
                outputTokens: 1200,
                totalTokens: 19200,
                cachedReadTokens: 4000,
                thoughtTokens: 300,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('usage sheet shows remaining and session totals', (tester) async {
    await tester.pumpWidget(build());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Usage'), findsOneWidget);
    expect(find.text('remaining'), findsOneWidget);
    expect(find.text('374.1k'), findsOneWidget);
    expect(find.text('This session'), findsOneWidget);
    expect(find.text('19.2k'), findsWidgets);
  });

  testWidgets('usage sheet survives 320pt at 2x', (tester) async {
    await tester.pumpWidget(build(scale: 2));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('usage sheet explains missing context data', (tester) async {
    await tester.pumpWidget(build(hasContext: false));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.text('This agent has not reported context usage yet.'),
      findsOneWidget,
    );
  });
}
