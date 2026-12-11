import 'package:agent_shell_mvp/pages/scan_page.dart';
import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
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

  retryTests();
}

/// A camera that fails or starts on demand, without the camera plugin.
class _FakeCamera extends MobileScannerController {
  _FakeCamera() : super(autoStart: false) {
    _fail();
  }

  int starts = 0;
  bool failNext = true;

  void _fail() {
    value = value.copyWith(
      isInitialized: true,
      isStarting: false,
      isRunning: false,
      error: const MobileScannerException(
        errorCode: MobileScannerErrorCode.genericError,
        errorDetails: MobileScannerErrorDetails(message: 'Camera is in use'),
      ),
    );
  }

  @override
  Future<void> start({
    CameraFacing? cameraDirection,
    CameraLensType? cameraLensType,
  }) async {
    starts += 1;
    if (failNext) {
      _fail();
      return;
    }
    value = value.copyWith(
      isInitialized: true,
      isStarting: false,
      isRunning: true,
      size: const Size(640, 480),
    );
  }

  @override
  Future<void> stop() async {
    value = value.copyWith(isRunning: false);
  }
}

void retryTests() {
  testWidgets('a camera retry that fails again says so', (tester) async {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    final camera = _FakeCamera();
    await tester.pumpWidget(MaterialApp(home: ScanPage(controller: camera)));
    // The scan line keeps animating; settle frame by frame instead.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    tester.takeException();

    expect(find.text('Camera unavailable'), findsOneWidget);
    expect(find.text('Camera is in use'), findsOneWidget);
    expect(find.text('Place the QR code inside the frame'), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();

    expect(camera.starts, 1);
    expect(find.text(AppStrings.current.t('scan.retryFailed')), findsOneWidget);
    expect(
      find.text('Place the QR code inside the frame'),
      findsNothing,
      reason: 'the frame stays away while the camera is down',
    );
  });

  testWidgets('a camera retry that works brings the frame back', (
    tester,
  ) async {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    final camera = _FakeCamera()..failNext = false;
    await tester.pumpWidget(MaterialApp(home: ScanPage(controller: camera)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    tester.takeException();
    expect(find.text('Camera unavailable'), findsOneWidget);

    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    tester.takeException();

    expect(camera.starts, 1);
    expect(find.text('Camera unavailable'), findsNothing);
    expect(find.text('Place the QR code inside the frame'), findsOneWidget);
  });
}
