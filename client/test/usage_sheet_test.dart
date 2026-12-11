import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/widgets/usage_sheet.dart';
import 'package:flutter/foundation.dart';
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

  Widget opener(BuildContext context) => Center(
    child: ElevatedButton(
      onPressed: () => showUsageSheet(
        context,
        contextUsed: 25900,
        contextSize: 400000,
        inputTokens: 18000,
        outputTokens: 1200,
        totalTokens: 19200,
      ),
      child: const Text('open'),
    ),
  );

  testWidgets('usage opens as a dialog in the middle of a wide window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(body: Builder(builder: opener)),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    // The dialog widget spans the window; its surface is the Material.
    final rect = tester.getRect(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first,
    );
    expect(rect.center, const Offset(640, 400), reason: 'centered');
    expect(rect.width, lessThanOrEqualTo(560));
    expect(rect.width, greaterThanOrEqualTo(500));
    expect(rect.top, greaterThan(24), reason: 'keeps clear of the window edge');
    expect(rect.bottom, lessThan(776));
    expect(find.text('Usage'), findsOneWidget);
    expect(find.text('374.1k'), findsOneWidget);
  });

  testWidgets('usage stays a bottom sheet on a phone', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(tester.view.reset);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(body: Builder(builder: opener)),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(Dialog), findsNothing);
    final rect = tester.getRect(find.byType(BottomSheet));
    expect(rect.bottom, 844, reason: 'anchored to the bottom edge');
  });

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
