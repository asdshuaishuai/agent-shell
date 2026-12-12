import 'dart:convert';

import 'package:agent_shell_mvp/l10n/locale_controller.dart';
import 'package:agent_shell_mvp/main.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/pages/workspace_picker_sheet.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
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

  void useNarrowTwoX(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  testWidgets('home, action sheet and connect sheet survive 320pt at 2x', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    useNarrowTwoX(tester);

    final controller = LocaleController();
    await controller.load();
    await tester.pumpWidget(AgentShellApp(localeController: controller));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('mini-app-example')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('mini-app-example')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Open'), findsOneWidget);

    // Dismiss the sheet, then open the unified connect sheet.
    Navigator.of(tester.element(find.text('Open'))).pop();
    await tester.pumpAndSettle();
    // Back to the top, however far down the page now reaches.
    await tester.scrollUntilVisible(
      find.byTooltip('Add'),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('ZCode'), findsOneWidget);
  });

  testWidgets('workspace picker scrolls at 320pt with 2x text', (tester) async {
    useNarrowTwoX(tester);
    final index = AgentWorkspaceIndex(
      workspaces: List.generate(
        8,
        (i) => AgentWorkspaceInfo(
          cwd: '/Users/test/projects/workspace-$i',
          name: 'workspace-$i-with-a-long-name',
          sessionCount: 3,
          sessions: List.generate(
            4,
            (j) => AgentTaskInfo(
              id: 'session-$i-$j',
              name: 'A very long task title for workspace $i item $j',
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showWorkspacePicker(context, index: index),
                child: const Text('Pick'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Choose a workspace'), findsOneWidget);
    expect(find.text('workspace-0-with-a-long-name'), findsOneWidget);
  });
}
