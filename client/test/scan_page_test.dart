import 'package:agent_shell_mvp/pages/scan_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('scan page keeps a close button pinned to the top', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: ScanPage()));
    await tester.pump(const Duration(milliseconds: 200));
    // The camera plugin has no test implementation; the page must still show
    // its own navigation.
    tester.takeException();

    final close = find.byTooltip('Close');
    expect(close, findsOneWidget);

    final rect = tester.getRect(close);
    expect(rect.top, lessThan(120));
    expect(rect.left, lessThan(100));

    expect(find.text('Scan an agent'), findsOneWidget);
    expect(find.text('Place the QR code inside the frame'), findsOneWidget);
  });
}
