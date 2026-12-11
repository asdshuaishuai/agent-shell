import 'dart:convert';

import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/mini_app_store.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('store starts empty: every app is user-added', () async {
    final store = MiniAppStore();
    await store.load();
    expect(store.isLoaded, isTrue);
    expect(store.apps, isEmpty);
  });

  test('store adds, renames, updates last URL and removes apps', () async {
    final store = MiniAppStore();
    await store.load();

    const app = MiniApp(
      id: 'custom',
      name: 'Custom',
      kind: MiniAppKind.web,
      accentHex: '#123456',
      web: WebSpec(
        transport: WebTransportKind.direct,
        url: 'https://example.com/',
      ),
    );
    await store.add(app);
    expect(store.apps.length, 1);

    await store.rename(app.id, 'Renamed');
    expect(store.apps.first.name, 'Renamed');

    await store.saveLastUrl(app, 'https://example.com/page');
    final saved = store.apps.firstWhere((item) => item.id == app.id);
    expect(saved.web?.lastUrl, 'https://example.com/page');
    await store.flush();

    final reloaded = MiniAppStore();
    await reloaded.load();
    final persisted = reloaded.apps.firstWhere((item) => item.id == app.id);
    expect(persisted.name, 'Renamed');
    expect(persisted.web?.lastUrl, 'https://example.com/page');

    await store.remove(app.id);
    expect(store.apps, isEmpty);
  });

  test(
    'last URL visits do not rebuild listeners and wait for a flush',
    () async {
      final store = MiniAppStore();
      await store.load();
      MiniApp app(String? url) => MiniApp(
        id: 'custom',
        name: 'Custom',
        kind: MiniAppKind.web,
        accentHex: '#123456',
        web: WebSpec(
          transport: WebTransportKind.direct,
          url: 'https://example.com/',
          lastUrl: url,
        ),
      );
      await store.add(app(null));

      var notifications = 0;
      store.addListener(() => notifications++);

      final before = store.apps.single;
      await store.saveLastUrl(before, 'https://example.com/a');
      await store.saveLastUrl(before, 'https://example.com/b');
      expect(store.apps.single.web?.lastUrl, 'https://example.com/b');
      expect(notifications, 0);

      // The write is debounced: a second store does not see it until flush().
      final early = MiniAppStore();
      await early.load();
      expect(early.apps.single.web?.lastUrl, isNull);

      await store.flush();
      final reloaded = MiniAppStore();
      await reloaded.load();
      expect(reloaded.apps.single.web?.lastUrl, 'https://example.com/b');
    },
  );

  test(
    'a later edit keeps the stored spec and flushes the pending URL',
    () async {
      final store = MiniAppStore();
      await store.load();
      const app = MiniApp(
        id: 'custom',
        name: 'Custom',
        kind: MiniAppKind.web,
        accentHex: '#123456',
        web: WebSpec(
          transport: WebTransportKind.direct,
          url: 'https://example.com/',
        ),
      );
      await store.add(app);

      // The WebView still holds the spec from before the user renamed the app.
      await store.rename(app.id, 'Renamed');
      await store.saveLastUrl(app, 'https://example.com/page');
      expect(store.apps.single.name, 'Renamed');
      expect(store.apps.single.web?.lastUrl, 'https://example.com/page');

      // Any other write also carries the pending last URL to disk.
      await store.insertAt(
        0,
        const MiniApp(
          id: 'other',
          name: 'Other',
          kind: MiniAppKind.web,
          accentHex: '#123456',
          web: WebSpec(
            transport: WebTransportKind.direct,
            url: 'https://example.org/',
          ),
        ),
      );
      final reloaded = MiniAppStore();
      await reloaded.load();
      expect(
        reloaded.apps.firstWhere((item) => item.id == app.id).web?.lastUrl,
        'https://example.com/page',
      );
    },
  );
  test('undo restores a swiped app at its original position', () async {
    final store = MiniAppStore();
    await store.load();

    MiniApp app(String id) => MiniApp(
      id: id,
      name: id,
      kind: MiniAppKind.web,
      accentHex: '#123456',
      web: const WebSpec(
        transport: WebTransportKind.direct,
        url: 'https://example.com/',
      ),
    );

    await store.add(app('a'));
    await store.add(app('b'));
    await store.add(app('c'));

    final index = store.indexOf('b');
    expect(index, 1);

    await store.remove('b');
    expect(store.apps.map((item) => item.id), ['a', 'c']);

    await store.insertAt(index, app('b'));
    expect(store.apps.map((item) => item.id), ['a', 'b', 'c']);

    // Undo must not duplicate an app that is already back.
    await store.insertAt(index, app('b'));
    expect(store.apps.map((item) => item.id), ['a', 'b', 'c']);
  });

  group('bridge tokens', () {
    late MemorySecureStore secrets;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      secrets = MemorySecureStore();
      secureStoreForTesting = secrets;
    });

    tearDown(() => secureStoreForTesting = null);

    MiniApp app(
      String target, {
      AcpTransportKind kind = AcpTransportKind.step,
    }) => MiniApp(
      id: 'bridge',
      name: 'StepCode',
      kind: MiniAppKind.acp,
      accentHex: '#D97706',
      acp: AcpSpec(transport: kind, target: target),
    );

    test('a token in a saved bridge URL moves into the secret store', () async {
      SharedPreferences.setMockInitialValues({
        'mini_apps_v2': jsonEncode([
          app('ws://192.168.1.10:8790/step?token=abc&cwd=/tmp').toJson(),
        ]),
      });
      final store = MiniAppStore();
      await store.load();
      expect(
        store.apps.single.acp?.target,
        'ws://192.168.1.10:8790/step?cwd=/tmp',
      );
      expect(await secrets.read('bridge-token:192.168.1.10:8790'), 'abc');

      // And it is written back without the token.
      final reloaded = MiniAppStore();
      await reloaded.load();
      expect(reloaded.apps.single.acp?.target, isNot(contains('token')));
    });

    test('adding a bridge app stores its token instead of its URL', () async {
      final store = MiniAppStore();
      await store.load();
      await store.add(app('wss://192.168.1.10:8790/step?token=abc'));
      expect(store.apps.single.acp?.target, 'wss://192.168.1.10:8790/step');
      expect(await secrets.read('bridge-token:192.168.1.10:8790'), 'abc');
    });

    test(
      'a generic app addressing a bridge by path moves its token too',
      () async {
        final store = MiniAppStore();
        await store.load();
        await store.add(
          app(
            'ws://192.168.1.10:8790/dsh?token=abc',
            kind: AcpTransportKind.websocket,
          ),
        );
        expect(store.apps.single.acp?.target, 'ws://192.168.1.10:8790/dsh');
        expect(await secrets.read('bridge-token:192.168.1.10:8790'), 'abc');
      },
    );

    test("another server's own token parameter stays in its URL", () async {
      final store = MiniAppStore();
      await store.load();
      await store.add(
        app(
          'wss://agent.example/ws?token=abc',
          kind: AcpTransportKind.websocket,
        ),
      );
      expect(store.apps.single.acp?.target, 'wss://agent.example/ws?token=abc');
      expect(secrets.isEmpty, isTrue);
    });

    test(
      'keeps the token in the URL when the secret store is sealed',
      () async {
        secureStoreForTesting = _SealedStore();
        final store = MiniAppStore();
        await store.load();
        await store.add(app('wss://192.168.1.10:8790/step?token=abc'));
        expect(
          store.apps.single.acp?.target,
          'wss://192.168.1.10:8790/step?token=abc',
        );
      },
    );
  });
}

/// A store that refuses every write, as a locked or unavailable keychain would.
class _SealedStore implements SecureStore {
  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {
    throw StateError('sealed');
  }

  @override
  Future<void> delete(String key) async {}
}
