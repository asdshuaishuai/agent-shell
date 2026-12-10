import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mini_app.dart';

class MiniAppStore extends ChangeNotifier {
  static const _storageKey = 'mini_apps_v2';

  final List<MiniApp> _apps = [];
  bool _loaded = false;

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
    notifyListeners();
  }

  Future<void> add(MiniApp app) async {
    _apps.add(app);
    await _persist();
    notifyListeners();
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

  Future<void> saveLastUrl(MiniApp app, String url) async {
    final web = app.web;
    if (web == null || web.lastUrl == url) return;
    await updateWeb(app, web.copyWith(lastUrl: url));
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(_apps.map((app) => app.toJson()).toList()),
    );
  }
}
