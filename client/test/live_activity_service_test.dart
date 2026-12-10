import 'package:agent_shell_mvp/services/live_activity_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('agent_shell/live_activity');

  void mockHandler(Future<Object?> Function(MethodCall call) handler) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => handler(call));
  }

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('show then clear reach the native bridge in order', () async {
    final calls = <MethodCall>[];
    mockHandler((call) async {
      calls.add(call);
      return true;
    });

    final show = LiveActivityService.showApproval(
      session: 'demo',
      title: 'Approval needed',
      tool: 'apply_patch',
      detail: '1 pending',
      count: 1,
    );
    final clear = LiveActivityService.clearApproval();
    await Future.wait([show, clear]);

    expect(calls.map((call) => call.method), ['showApproval', 'clearApproval']);
    expect(calls.first.arguments, {
      'session': 'demo',
      'title': 'Approval needed',
      'tool': 'apply_patch',
      'detail': '1 pending',
      'count': 1,
    });
  });

  test('a missing native bridge is tolerated', () async {
    mockHandler((call) async => throw MissingPluginException());

    await expectLater(
      LiveActivityService.showApproval(
        session: 'demo',
        title: 't',
        tool: 'tool',
        detail: 'd',
        count: 2,
      ),
      completes,
    );
    await expectLater(LiveActivityService.clearApproval(), completes);
  });

  test('a platform failure is tolerated', () async {
    mockHandler((call) async => throw PlatformException(code: 'disabled'));

    await expectLater(LiveActivityService.clearApproval(), completes);
  });
}
