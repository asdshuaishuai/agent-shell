import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How the workbench is arranged, as the user left it.
///
/// Every size is in logical pixels and is kept within the range the shell can
/// still draw: a bar dragged to nothing or over the whole window would lock
/// the user out of the conversation.
@immutable
class WorkbenchLayout {
  const WorkbenchLayout({
    this.sidebarOpen = true,
    this.sidebarWidth = defaultSidebarWidth,
    this.sidebarView = defaultSidebarView,
    this.auxOpen = true,
    this.auxWidth = defaultAuxWidth,
    this.auxPane = defaultAuxPane,
    this.bottomOpen = false,
    this.bottomHeight = defaultBottomHeight,
    this.bottomPane = defaultBottomPane,
    this.splitFraction = defaultSplitFraction,
  });

  static const defaultSidebarWidth = 260.0;
  static const defaultAuxWidth = 300.0;
  static const defaultBottomHeight = 220.0;
  static const defaultAuxPane = 'plan';
  static const defaultBottomPane = 'output';
  static const defaultSplitFraction = 0.5;

  /// Wide layouts only: the sidebar beside the agents.
  final bool sidebarOpen;
  final double sidebarWidth;
  static const sidebarMin = 200.0;
  static const sidebarMax = 440.0;

  /// What the sidebar shows: the tasks of an agent, or the files of the
  /// workspace at hand.
  final String sidebarView;
  static const defaultSidebarView = 'tasks';

  /// Wide layouts only: plan, usage, the model and settings of the task, or
  /// the details of one subagent.
  final bool auxOpen;
  final double auxWidth;
  final String auxPane;
  static const auxMin = 240.0;
  static const auxMax = 480.0;

  /// The panel under the conversation: output, changes or subagents.
  final bool bottomOpen;
  final double bottomHeight;
  final String bottomPane;
  static const bottomMin = 120.0;
  static const bottomMax = 520.0;

  /// Where the splitter of two conversations side by side stands, as a share
  /// of the width the two of them take.
  final double splitFraction;

  WorkbenchLayout copyWith({
    bool? sidebarOpen,
    double? sidebarWidth,
    String? sidebarView,
    bool? auxOpen,
    double? auxWidth,
    String? auxPane,
    bool? bottomOpen,
    double? bottomHeight,
    String? bottomPane,
    double? splitFraction,
  }) => WorkbenchLayout(
    sidebarOpen: sidebarOpen ?? this.sidebarOpen,
    sidebarWidth: sidebarWidth ?? this.sidebarWidth,
    sidebarView: sidebarView ?? this.sidebarView,
    auxOpen: auxOpen ?? this.auxOpen,
    auxWidth: auxWidth ?? this.auxWidth,
    auxPane: auxPane ?? this.auxPane,
    bottomOpen: bottomOpen ?? this.bottomOpen,
    bottomHeight: bottomHeight ?? this.bottomHeight,
    bottomPane: bottomPane ?? this.bottomPane,
    splitFraction: splitFraction ?? this.splitFraction,
  );

  Map<String, Object> toJson() => {
    'sidebarOpen': sidebarOpen,
    'sidebarWidth': sidebarWidth,
    'sidebarView': sidebarView,
    'auxOpen': auxOpen,
    'auxWidth': auxWidth,
    'auxPane': auxPane,
    'bottomOpen': bottomOpen,
    'bottomHeight': bottomHeight,
    'bottomPane': bottomPane,
    'splitFraction': splitFraction,
  };

  /// Reads what an earlier run left. Anything missing or out of range falls
  /// back to its default, so a layout written by another version still opens.
  factory WorkbenchLayout.fromJson(Object? json) {
    if (json is! Map) return const WorkbenchLayout();
    double size(String key, double fallback, double min, double max) {
      final value = json[key];
      return value is num && value.isFinite
          ? value.clamp(min, max).toDouble()
          : fallback;
    }

    String pane(String key, String fallback, Set<String> allowed) {
      final value = json[key];
      return value is String && allowed.contains(value) ? value : fallback;
    }

    final split = json['splitFraction'];
    return WorkbenchLayout(
      sidebarOpen: json['sidebarOpen'] is bool
          ? json['sidebarOpen'] as bool
          : true,
      sidebarWidth: size(
        'sidebarWidth',
        defaultSidebarWidth,
        sidebarMin,
        sidebarMax,
      ),
      auxOpen: json['auxOpen'] is bool ? json['auxOpen'] as bool : true,
      auxWidth: size('auxWidth', defaultAuxWidth, auxMin, auxMax),
      sidebarView: pane('sidebarView', defaultSidebarView, sidebarViews),
      auxPane: pane('auxPane', defaultAuxPane, auxPanes),
      bottomOpen: json['bottomOpen'] is bool
          ? json['bottomOpen'] as bool
          : false,
      bottomHeight: size(
        'bottomHeight',
        defaultBottomHeight,
        bottomMin,
        bottomMax,
      ),
      bottomPane: pane('bottomPane', defaultBottomPane, bottomPanes),
      splitFraction: split is num && split.isFinite
          ? split.clamp(0.2, 0.8).toDouble()
          : defaultSplitFraction,
    );
  }

  /// The sidebar shows one of these.
  static const sidebarViews = {'tasks', 'files'};

  /// The auxiliary bar shows one of these.
  static const auxPanes = {'plan', 'usage', 'model', 'subagents'};

  /// The bottom panel shows one of these.
  static const bottomPanes = {'output', 'changes', 'subagents'};

  @override
  bool operator ==(Object other) =>
      other is WorkbenchLayout &&
      other.sidebarOpen == sidebarOpen &&
      other.sidebarWidth == sidebarWidth &&
      other.sidebarView == sidebarView &&
      other.auxOpen == auxOpen &&
      other.auxWidth == auxWidth &&
      other.auxPane == auxPane &&
      other.bottomOpen == bottomOpen &&
      other.bottomHeight == bottomHeight &&
      other.bottomPane == bottomPane &&
      other.splitFraction == splitFraction;

  @override
  int get hashCode => Object.hash(
    sidebarOpen,
    sidebarWidth,
    sidebarView,
    auxOpen,
    auxWidth,
    auxPane,
    bottomOpen,
    bottomHeight,
    bottomPane,
    splitFraction,
  );
}

/// Keeps [layout] and writes it down once the user stops dragging.
class LayoutStore extends ChangeNotifier {
  LayoutStore._(this._prefs, this._layout);

  static const storageKey = 'workbench_layout_v1';

  /// A layout with defaults, for tests and for while none was read.
  LayoutStore.inMemory() : _prefs = null, _layout = const WorkbenchLayout();

  /// One that starts from [layout] and writes nothing down, for tests.
  factory LayoutStore.withLayout(WorkbenchLayout layout) =>
      LayoutStore._(null, layout);

  final SharedPreferences? _prefs;
  WorkbenchLayout _layout;
  Timer? _saveTimer;

  WorkbenchLayout get layout => _layout;

  /// Reads the layout the user left; a first start gets the defaults.
  static Future<LayoutStore> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final layout = WorkbenchLayout.fromJson(
        _decode(prefs.getString(storageKey)),
      );
      return LayoutStore._(prefs, layout);
    } on Object {
      // No preferences on this platform, or none readable: keep it in memory.
      return LayoutStore.inMemory();
    }
  }

  static Object? _decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } on Object {
      return null;
    }
  }

  /// Applies [change] and tells the views. Writing it down waits a moment, so
  /// a splitter being dragged does not write on every pixel.
  void update(WorkbenchLayout Function(WorkbenchLayout layout) change) {
    final next = change(_layout);
    if (next == _layout) return;
    _layout = next;
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), _save);
  }

  Future<void> _save() async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      await prefs.setString(storageKey, jsonEncode(_layout.toJson()));
    } on Object {
      // The layout is a convenience; failing to keep it is not worth telling.
    }
  }

  /// Writes now what is pending, when the app is about to go away.
  Future<void> flush() async {
    if (_saveTimer == null) return;
    _saveTimer!.cancel();
    _saveTimer = null;
    await _save();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}
