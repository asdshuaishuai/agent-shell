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

  testWidgets('opens the bundled open-source license page at 320pt/2x', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final controller = LocaleController();
    await controller.load();
    await tester.pumpWidget(AgentShellApp(localeController: controller));
    await tester.pumpAndSettle();

    final licenses = find.text('Open-source licenses');
    await tester.scrollUntilVisible(
      licenses,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.tap(licenses);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(LicensePage), findsOneWidget);
  });
}
