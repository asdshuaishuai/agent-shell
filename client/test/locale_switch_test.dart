import 'package:agent_shell_mvp/l10n/locale_controller.dart';
import 'package:agent_shell_mvp/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('language menu switches Simplified, Traditional and English', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final controller = LocaleController();
    await controller.load();

    await tester.pumpWidget(AgentShellApp(localeController: controller));
    await tester.pumpAndSettle();

    expect(find.text('One shell for every agent'), findsOneWidget);

    Future<void> pick(String label) async {
      await tester.tap(find.byIcon(Icons.translate_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await pick('简体中文');
    expect(find.text('一个入口，连接所有 Agent'), findsOneWidget);

    await pick('繁體中文');
    expect(find.text('一個入口，連接所有 Agent'), findsOneWidget);

    await pick('English');
    expect(find.text('One shell for every agent'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('app_locale_v1'), 'en');
  });
}
