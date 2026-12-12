import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mini_app.dart';
import 'bridge_agents.dart';
import 'bridge_credentials.dart';

class MiniAppStore extends ChangeNotifier {
  static const _storageKey = 'mini_apps_v2';

  final List<MiniApp> _apps = [];
  bool _loaded = false;
  Timer? _lastUrlTimer;
  bool _lastUrlDirty = false;

  List<MiniApp> get apps => List.unmodifiable(_apps);
  bool get isLoaded => _loaded;

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    _apps.clear();
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw) as List;
        _apps.addAll(
          decoded.map(
            (item) => MiniApp.fromJson((item as Map).cast<String, dynamic>()),
          ),
        );
      } on Object {
        // Corrupt or downgraded local data: start empty instead of throwing.
        _apps.clear();
      }
    }
    _loaded = true;
    if (await _absorbTokens()) await _persist();
    notifyListeners();
  }

  /// Lists [apps] as they are, read from nowhere: for showing fixed data,
  /// and under test. Nothing is written until something changes them.
  void adopt(Iterable<MiniApp> apps) {
    _apps
      ..clear()
      ..addAll(apps);
    _loaded = true;
    notifyListeners();
  }

  Future<void> add(MiniApp app) async {
    _apps.add(await _withoutUrlToken(app));
    await _persist();
    notifyListeners();
  }

  /// Moves bridge tokens out of saved URLs, for apps added by an older build
  /// that kept `?token=` in the URL. Returns whether anything changed.
  Future<bool> _absorbTokens() async {
    var changed = false;
    for (var index = 0; index < _apps.length; index++) {
      final cleaned = await _withoutUrlToken(_apps[index]);
      if (!identical(cleaned, _apps[index])) {
        _apps[index] = cleaned;
        changed = true;
      }
    }
    return changed;
  }

  /// The same app with its bridge token moved into the secret store.
  ///
  /// Only a bridge target is touched; another server may expect its own
  /// `token` query parameter. When the store cannot be written the URL is
  /// kept as it is, so the connection still has the token.
  static Future<MiniApp> _withoutUrlToken(MiniApp app) async {
    final spec = app.acp;
    if (spec == null) return app;
    final bridge =
        BridgeAgent.forTransport(spec.transport) != null ||
        BridgeAgent.isBridgeTarget(spec.target);
    if (!bridge) return app;
    final String target;
    try {
      target = await BridgeCredentials.absorbToken(spec.target, bridge: true);
    } on Object {
      return app;
    }
    if (target == spec.target) return app;
    return app.copyWith(
      acp: AcpSpec(
        transport: spec.transport,
        target: target,
        args: spec.args,
        cwd: spec.cwd,
      ),
    );
  }

  Future<void> remove(String id) async {
    final index = _apps.indexWhere((app) => app.id == id);
    if (index == -1) return;
    _apps.removeAt(index);
    // Notify before persisting so a swipe-dismissed card leaves the tree in
    // the same frame.
    notifyListeners();
    await _persist();
  }

  int indexOf(String id) => _apps.indexWhere((app) => app.id == id);

  /// Puts a previously removed app back at [index]; used for undo.
  Future<void> insertAt(int index, MiniApp app) async {
    if (_apps.any((item) => item.id == app.id)) return;
    final target = index.clamp(0, _apps.length);
    _apps.insert(target, app);
    notifyListeners();
    await _persist();
  }

  Future<void> rename(String id, String name) async {
    final index = _apps.indexWhere((item) => item.id == id);
    if (index == -1) return;
    _apps[index] = _apps[index].copyWith(name: name);
    await _persist();
    notifyListeners();
  }

  Future<void> updateWeb(MiniApp app, WebSpec web) async {
    final index = _apps.indexWhere((item) => item.id == app.id);
    if (index == -1) return;
    // Keep the current name/other fields; the caller may hold a stale copy.
    _apps[index] = _apps[index].copyWith(web: web);
    await _persist();
    notifyListeners();
  }

  Future<void> updateIcon(String id, String iconFile) async {
    final index = _apps.indexWhere((item) => item.id == id);
    if (index == -1 || _apps[index].iconFile == iconFile) return;
    _apps[index] = _apps[index].copyWith(iconFile: iconFile);
    notifyListeners();
    await _persist();
  }

  /// Persists the last visited URL without rebuilding the home list: nothing
  /// on the home screen renders `lastUrl`, and a WebView can navigate many
  /// times per minute. The disk write waits for [lastUrlWriteDelay]; call
  /// [flush] when the app is about to leave the foreground.
  static const lastUrlWriteDelay = Duration(milliseconds: 500);

  Future<void> saveLastUrl(MiniApp app, String url) async {
    final index = _apps.indexWhere((item) => item.id == app.id);
    if (index == -1) return;
    // The caller may hold a copy from before the app was edited; extend the
    // stored spec instead of the one it passed in.
    final web = _apps[index].web;
    if (web == null || web.lastUrl == url) return;
    _apps[index] = _apps[index].copyWith(web: web.copyWith(lastUrl: url));
    _lastUrlDirty = true;
    _lastUrlTimer?.cancel();
    _lastUrlTimer = Timer(lastUrlWriteDelay, () {
      _lastUrlTimer = null;
      unawaited(_persist());
    });
  }

  /// Writes a pending last-URL change now. iOS can suspend the process right
  /// after a navigation, so this runs on [AppLifecycleState.paused] and when
  /// the store is disposed.
  Future<void> flush() async {
    if (!_lastUrlDirty) return;
    await _persist();
  }

  @override
  void dispose() {
    _lastUrlTimer?.cancel();
    _lastUrlTimer = null;
    // Nothing listens any more, but the write still has to reach disk.
    unawaited(_lastUrlDirty ? _persist() : Future<void>.value());
    super.dispose();
  }

  Future<void> _persist() async {
    // Every write serialises the whole list, so it also covers a pending
    // last-URL change.
    _lastUrlTimer?.cancel();
    _lastUrlTimer = null;
    _lastUrlDirty = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(_apps.map((app) => app.toJson()).toList()),
    );
  }
}
