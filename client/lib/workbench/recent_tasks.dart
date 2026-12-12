import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A task the user had in front of them, to find again from the start page.
///
/// What tells the task apart from the agent's point of view is its session;
/// a task that has not got one yet is told apart by its workspace alone.
@immutable
class RecentTask {
  const RecentTask({
    required this.agentId,
    required this.agentName,
    required this.cwd,
    required this.workspaceName,
    required this.lastUsed,
    this.sessionId,
    this.title,
  });

  /// The mini app the task was started of.
  final String agentId;
  final String agentName;

  /// Where the task lives. Empty for an agent that has no workspaces.
  final String cwd;
  final String workspaceName;

  /// The agent's own id of the task, once it said so.
  final String? sessionId;

  /// What the task was called when it was left; the workspace's name stands
  /// in for one.
  final String? title;

  final DateTime lastUsed;

  /// What the start page says about the task.
  String get name => title?.trim().isNotEmpty == true ? title! : workspaceName;

  RecentTask copyWith({
    String? agentName,
    String? cwd,
    String? workspaceName,
    String? sessionId,
    String? title,
    DateTime? lastUsed,
  }) => RecentTask(
    agentId: agentId,
    agentName: agentName ?? this.agentName,
    cwd: cwd ?? this.cwd,
    workspaceName: workspaceName ?? this.workspaceName,
    sessionId: sessionId ?? this.sessionId,
    title: title ?? this.title,
    lastUsed: lastUsed ?? this.lastUsed,
  );

  Map<String, Object?> toJson() => {
    'agentId': agentId,
    'agentName': agentName,
    'cwd': cwd,
    'workspaceName': workspaceName,
    if (sessionId != null) 'sessionId': sessionId,
    if (title != null) 'title': title,
    'lastUsed': lastUsed.millisecondsSinceEpoch,
  };

  static RecentTask? fromJson(Object? json) {
    if (json is! Map) return null;
    String? text(String key) => json[key] as String?;
    final agentId = text('agentId');
    final lastUsed = json['lastUsed'];
    if (agentId == null || agentId.isEmpty || lastUsed is! int) return null;
    return RecentTask(
      agentId: agentId,
      agentName: text('agentName') ?? agentId,
      cwd: text('cwd') ?? '',
      workspaceName: text('workspaceName') ?? '',
      sessionId: text('sessionId'),
      title: text('title'),
      lastUsed: DateTime.fromMillisecondsSinceEpoch(lastUsed),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RecentTask &&
      other.agentId == agentId &&
      other.cwd == cwd &&
      other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(agentId, cwd, sessionId);
}

/// The tasks the user had in front of them, most recent first, as the start
/// page lists them.
class RecentTasksStore extends ChangeNotifier {
  RecentTasksStore._(this._prefs, this._tasks);

  static const storageKey = 'workbench_recent_tasks_v1';

  /// How many the start page keeps.
  static const keep = 8;

  /// One that starts from [tasks] and writes nothing down, for tests.
  RecentTasksStore.inMemory([List<RecentTask> tasks = const []])
    : this._(null, List.of(tasks));

  final SharedPreferences? _prefs;
  List<RecentTask> _tasks;

  /// Reads what was kept; a first start has nothing.
  static Future<RecentTasksStore> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      final tasks = <RecentTask>[];
      if (raw != null && raw.isNotEmpty) {
        for (final entry in jsonDecode(raw) as List) {
          final task = RecentTask.fromJson(entry);
          if (task != null) tasks.add(task);
        }
      }
      return RecentTasksStore._(prefs, tasks);
    } on Object {
      // No preferences on this platform, or none readable: keep them in mind.
      return RecentTasksStore.inMemory();
    }
  }

  List<RecentTask> get tasks => List.unmodifiable(_tasks);

  /// Puts [task] first, and keeps it once: an entry for the same task goes.
  ///
  /// A task gets its session only once it is connected, so an entry from
  /// before that has none: it is the one made way for when the session is
  /// known.
  void touch(RecentTask task) {
    _tasks.removeWhere((other) => other == task);
    if (task.sessionId != null) {
      final early = _tasks.indexWhere(
        (other) =>
            other.agentId == task.agentId &&
            other.cwd == task.cwd &&
            other.sessionId == null,
      );
      if (early >= 0) _tasks.removeAt(early);
    }
    _tasks.insert(0, task);
    if (_tasks.length > keep) _tasks.removeRange(keep, _tasks.length);
    notifyListeners();
    _save();
  }

  /// Takes [task] off the list. The task itself is left as it is.
  void forget(RecentTask task) {
    final before = _tasks.length;
    _tasks.removeWhere((other) => other == task);
    if (_tasks.length == before) return;
    notifyListeners();
    _save();
  }

  /// Takes off every task of an agent that is gone from the app.
  void forgetAgent(String agentId) {
    final before = _tasks.length;
    _tasks.removeWhere((other) => other.agentId == agentId);
    if (_tasks.length == before) return;
    notifyListeners();
    _save();
  }

  Future<void> _save() async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      await prefs.setString(
        storageKey,
        jsonEncode([for (final task in _tasks) task.toJson()]),
      );
    } on Object {
      // The list is a convenience; failing to keep it is not worth telling.
    }
  }
}
