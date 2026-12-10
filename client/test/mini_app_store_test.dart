import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/mini_app_store.dart';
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

    final reloaded = MiniAppStore();
    await reloaded.load();
    final persisted = reloaded.apps.firstWhere((item) => item.id == app.id);
    expect(persisted.name, 'Renamed');
    expect(persisted.web?.lastUrl, 'https://example.com/page');

    await store.remove(app.id);
    expect(store.apps, isEmpty);
  });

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
}
