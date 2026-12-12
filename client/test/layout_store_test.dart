import 'package:agent_shell_mvp/workbench/layout_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a first start opens with the defaults', () async {
    final store = await LayoutStore.load();
    addTearDown(store.dispose);

    expect(store.layout, const WorkbenchLayout());
    expect(store.layout.sidebarWidth, 260);
    expect(store.layout.auxPane, 'plan');
    expect(store.layout.bottomOpen, isFalse);
  });

  test('the arrangement is read back the way it was left', () async {
    final store = await LayoutStore.load();
    store.update(
      (layout) => layout.copyWith(
        sidebarWidth: 320,
        auxOpen: false,
        auxPane: 'usage',
        bottomOpen: true,
        bottomHeight: 300,
        bottomPane: 'changes',
        splitFraction: 0.6,
        sidebarView: 'files',
      ),
    );
    await store.flush();
    store.dispose();

    final again = await LayoutStore.load();
    addTearDown(again.dispose);
    expect(again.layout.sidebarWidth, 320);
    expect(again.layout.auxOpen, isFalse);
    expect(again.layout.auxPane, 'usage');
    expect(again.layout.bottomOpen, isTrue);
    expect(again.layout.bottomHeight, 300);
    expect(again.layout.bottomPane, 'changes');
    expect(again.layout.splitFraction, 0.6);
    expect(again.layout.sidebarView, 'files');
  });

  test('what was left before, or dragged out of range, still opens', () async {
    SharedPreferences.setMockInitialValues({
      // Written by hand: a real run could not have encoded the infinity.
      LayoutStore.storageKey:
          '{"sidebarWidth": 10, "auxWidth": 9000, "auxPane": "something else", '
          '"sidebarView": "search", "bottomHeight": "tall", "splitFraction": 1e999}',
    });
    final store = await LayoutStore.load();
    addTearDown(store.dispose);

    expect(store.layout.sidebarWidth, WorkbenchLayout.sidebarMin);
    expect(store.layout.auxWidth, WorkbenchLayout.auxMax);
    expect(store.layout.auxPane, WorkbenchLayout.defaultAuxPane);
    expect(store.layout.bottomHeight, WorkbenchLayout.defaultBottomHeight);
    expect(store.layout.splitFraction, 0.5);
    expect(store.layout.sidebarOpen, isTrue);
    expect(store.layout.sidebarView, WorkbenchLayout.defaultSidebarView);
  });

  test('a layout that cannot be read is the default one', () async {
    SharedPreferences.setMockInitialValues({
      LayoutStore.storageKey: '{not json',
    });
    final store = await LayoutStore.load();
    addTearDown(store.dispose);

    expect(store.layout, const WorkbenchLayout());
  });

  test('a change is told once and no change is not told', () async {
    final store = LayoutStore.inMemory();
    addTearDown(store.dispose);
    var told = 0;
    store.addListener(() => told += 1);

    store.update((layout) => layout.copyWith(sidebarOpen: false));
    expect(told, 1);
    expect(store.layout.sidebarOpen, isFalse);

    store.update((layout) => layout.copyWith(sidebarOpen: false));
    expect(told, 1);
  });

  test(
    'a store without preferences keeps the layout for the session',
    () async {
      final store = LayoutStore.inMemory();
      addTearDown(store.dispose);

      store.update((layout) => layout.copyWith(bottomOpen: true));
      await store.flush();

      expect(store.layout.bottomOpen, isTrue);
    },
  );
}
