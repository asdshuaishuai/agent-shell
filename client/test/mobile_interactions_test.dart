import 'dart:convert';

import 'package:agent_shell_mvp/l10n/locale_controller.dart';
import 'package:agent_shell_mvp/main.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sample = MiniApp(
    id: 'example',
    name: 'Example',
    kind: MiniAppKind.web,
    accentHex: '#4F46E5',
    web: WebSpec(
      transport: WebTransportKind.direct,
      url: 'https://example.com/',
    ),
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'mini_apps_v2': jsonEncode([sample.toJson()]),
    });
  });

  Future<void> pumpHome(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = LocaleController();
    await controller.load();
    await tester.pumpWidget(AgentShellApp(localeController: controller));
    await tester.pumpAndSettle();
  }

  testWidgets('long press opens the mini app action sheet', (tester) async {
    await pumpHome(tester);

    await tester.longPress(find.text('Example'));
    await tester.pumpAndSettle();

    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
  });

  testWidgets('swipe left removes an app and undo restores it', (tester) async {
    await pumpHome(tester);

    await tester.drag(
      find.byKey(const ValueKey('mini-app-example')),
      const Offset(-600, 0),
    );
    await tester.pumpAndSettle();

    expect(find.text('Example'), findsNothing);
    expect(find.textContaining('Removed'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(find.text('Example'), findsOneWidget);
  });

  testWidgets('add Web opens a bottom sheet form on phones', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pumpHome(tester);

    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Web URL'));
    // A focused field keeps the cursor alive, so settle by a fixed frame
    // count instead of pumpAndSettle.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Add Web mini app'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('ZCode offers Web and the plugin bridge', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await pumpHome(tester);

    await tester.tap(find.text('Add an agent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ZCode'));
    await tester.pumpAndSettle();

    expect(find.text('ZCode Web'), findsOneWidget);
    expect(find.text('ZCode Plugin'), findsOneWidget);
  });

  testWidgets('connect sheet lists named agents and generic connections', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pumpHome(tester);

    await tester.tap(find.text('Add an agent'));
    await tester.pumpAndSettle();

    expect(find.text('ZCode'), findsOneWidget);
    expect(find.text('StepCode'), findsOneWidget);
    expect(find.text('MiniMax Code'), findsOneWidget);
    expect(find.text('DeepSeek Harness'), findsOneWidget);
    expect(find.text('Claude Code'), findsOneWidget);
    expect(find.text('Codex'), findsOneWidget);
    expect(find.text('Web URL'), findsOneWidget);
    expect(find.text('Remote agent'), findsOneWidget);
    expect(find.text('Local agent'), findsOneWidget);
  });
}
