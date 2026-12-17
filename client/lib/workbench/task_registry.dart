import 'dart:async';

import 'package:flutter/foundation.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../models/workspace_selection.dart';
import '../services/agent_settings_store.dart';
import '../services/bridge_agents.dart';
import '../services/live_activity_service.dart';
import 'task_controller.dart';
import 'workspace_change.dart';

/// What a tab of the workbench holds: a task, a change the task made to a
/// file, or a file of the task's workspace.
sealed class WorkbenchTab {
  /// What the tab strip, the palette and the keys know the tab by.
  String get id;
}

/// A tab that belongs to a task and goes when the task does: a change it
/// made to a file, or a file of its workspace.
sealed class TaskTab extends WorkbenchTab {
  /// The task whose tab it is.
  String get taskId;

  /// Where the file is, from the workspace's folder.
  String get path;
}

/// A task the workbench keeps open, i.e. one tab.
class TaskEntry implements WorkbenchTab {
  TaskEntry({
    required this.id,
    required this.controller,
    required this.agentId,
    required this.lastUsed,
  });

  /// Stable for as long as the workbench lives.
  final TaskController controller;

  /// The task this tab shows; see [WorkbenchTab.id].
  @override
  final String id;

  /// Agents served by one bridge share a host pool; this is whose.
  final String agentId;

  /// When the user last had this task in front of them.
  DateTime lastUsed;

  /// What the tab says.
  String get title {
    final selection = controller.selection;
    if (selection == null) return controller.app.name;
    return selection.taskTitle ?? selection.workspaceName;
  }
}

/// What the workbench shows about a task that is not in front.
typedef TaskSummary = ({
  bool connecting,
  bool busy,
  bool waiting,
  bool suspended,
  bool failed,
  bool hasSettings,
  String taskKey,
});

/// Every task the workbench has open, and which one is in front.
///
/// Tasks are real sessions. Each agent keeps a limited number of them alive,
/// so opening one more gives up the session of the task that has gone
/// unattended longest; a task that is running a turn or waiting for the user
/// is never asked to.
///
/// Requests waiting for the user are counted over every task for what the
/// system shows outside the app, so one task clearing its own never hides
/// another's.
class TaskRegistry extends ChangeNotifier {
  TaskRegistry({
    this.sessionFactory,
    this.defaultMaxHosts = 2,
    AgentSettingsStore? settingsStore,
  }) : settingsStore = settingsStore ?? AgentSettingsStore.inMemory();

  /// Opens real sessions while null, see `WorkbenchPage.debugSessionFactory`.
  final AgentSessionFactory? sessionFactory;

  /// Sessions an agent keeps alive when its bridge has not said.
  final int defaultMaxHosts;

  /// What the user chose for each agent before; every task starts there.
  final AgentSettingsStore settingsStore;

  /// A StepCode start is called slow after this long, see [TaskController].
  final Duration slowStartAfter = TaskController.slowStartDefault;

  final List<TaskEntry> _tasks = [];
  final Map<String, int> _maxHosts = {};
  final Map<String, TaskSummary> _summaries = {};
  final Map<String, VoidCallback> _listeners = {};
  int _approvalsShown = 0;
  String? _activeId;
  int _created = 0;
  bool _closed = false;

  /// Open tasks, in tab order.
  List<TaskEntry> get tasks => List.unmodifiable(_tasks);

  /// The task in front, when there is one.
  TaskEntry? get active => _activeId == null ? null : byId(_activeId!);

  TaskEntry? byId(String id) {
    for (final entry in _tasks) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// The open task that is [selection], when there is one.
  TaskEntry? find(MiniApp app, WorkspaceSelection selection) {
    final agentId = agentIdOf(app);
    for (final entry in _tasks) {
      if (entry.agentId != agentId) continue;
      final open = entry.controller.selection;
      if (open == null) continue;
      if (open.cwd == selection.cwd && open.sessionId == selection.sessionId) {
        return entry;
      }
    }
    return null;
  }

  /// Sessions [agentId] keeps alive, as its bridge said.
  int maxHostsFor(String agentId) => _maxHosts[agentId] ?? defaultMaxHosts;

  /// Remembers how many sessions the bridge of [agentId] keeps alive.
  void noteMaxHosts(String agentId, int maxHosts) {
    if (maxHosts < 1 || _maxHosts[agentId] == maxHosts) return;
    _maxHosts[agentId] = maxHosts;
  }

  /// The task shown beside the one in front, when there is one. Both are in
  /// the user's sight, so both keep their session while a task out of sight
  /// can give one up.
  ///
  /// Kept by whatever arranges the tabs, see `WorkbenchController`.
  String? besideId;

  /// Notes that the user was at the task [id] now. It is the last to give up
  /// its session.
  void touch(String id) {
    final entry = byId(id);
    if (entry != null) entry.lastUsed = DateTime.now();
  }

  /// Opens a task for [app] and puts it in front. It connects on its own;
  /// how that goes is in the entry's controller.
  Future<TaskEntry> open(
    MiniApp app, {
    WorkspaceSelection? selection,
    String? target,
  }) async {
    await makeRoomFor(app);
    final entry = TaskEntry(
      id: 'task-${++_created}',
      agentId: agentIdOf(app),
      lastUsed: DateTime.now(),
      controller: TaskController(
        app: app,
        sessionFactory: sessionFactory,
        slowStartAfter: slowStartAfter,
        settingsStore: settingsStore,
      ),
    );
    _listen(entry);
    _tasks.add(entry);
    entry.controller.onApprovalsChanged = _syncApprovalActivity;
    _summaries[entry.id] = summaryOf(entry.controller);
    _activeId = entry.id;
    notifyListeners();
    unawaited(entry.controller.connect(selection: selection, target: target));
    return entry;
  }

  /// Gives up the session of the task that has gone unattended longest when
  /// [app]'s agent is at its limit, so the next task can connect.
  ///
  /// A task in sight, in front or beside, is asked after every one out of
  /// sight: only when none of those can give up a session does the one in
  /// sight that was left longest.
  Future<void> makeRoomFor(MiniApp app) async {
    final agentId = agentIdOf(app);
    final live = _tasks
        .where((entry) => entry.agentId == agentId)
        .where((entry) => entry.controller.session != null)
        .toList();
    if (live.length < maxHostsFor(agentId)) return;
    TaskEntry? oldest;
    TaskEntry? oldestInSight;
    for (final entry in live) {
      if (!entry.controller.canSuspend) continue;
      final inSight = entry.id == _activeId || entry.id == besideId;
      final among = inSight ? oldestInSight : oldest;
      if (among == null || entry.lastUsed.isBefore(among.lastUsed)) {
        if (inSight) {
          oldestInSight = entry;
        } else {
          oldest = entry;
        }
      }
    }
    // Nobody can give up a session: the bridge refuses the new task instead,
    // which that task shows with a way to retry.
    await (oldest ?? oldestInSight)?.controller.suspend();
  }

  /// Puts [id] in front. A task that had given up its session gets it back.
  void activate(String id) {
    final entry = byId(id);
    if (entry == null || _activeId == id) return;
    _activeId = id;
    entry.lastUsed = DateTime.now();
    notifyListeners();
    if (entry.controller.suspended) unawaited(entry.controller.resume());
  }

  /// Closes the task for good: its session ends and its conversation is not
  /// kept. The task next to it comes in front.
  Future<void> close(String id) async {
    final index = _tasks.indexWhere((entry) => entry.id == id);
    if (index < 0) return;
    final wasActive = _activeId == id;
    final entry = _tasks.removeAt(index);
    _unlisten(entry);
    _summaries.remove(id);
    if (wasActive) {
      final next = _tasks.isEmpty
          ? null
          : _tasks[index < _tasks.length ? index : _tasks.length - 1];
      _activeId = next?.id;
      if (next != null) {
        next.lastUsed = DateTime.now();
        if (next.controller.suspended) unawaited(next.controller.resume());
      }
    }
    notifyListeners();
    _syncApprovalActivity();
    await entry.controller.close();
  }

  /// Ends every task; call once the workbench itself is gone.
  Future<void> closeAll() async {
    if (_closed) return;
    _closed = true;
    final entries = List<TaskEntry>.of(_tasks);
    for (final entry in entries) {
      _unlisten(entry);
    }
    _tasks.clear();
    _activeId = null;
    _summaries.clear();
    _syncApprovalActivity();
    dispose();
    for (final entry in entries) {
      await entry.controller.close();
    }
  }

  /// The task's badges, for the tab and the status bar.
  TaskSummary summaryOf(TaskController controller) {
    final selection = controller.selection;
    return (
      connecting: controller.connecting,
      busy: controller.busy,
      waiting: controller.pendingApprovals.isNotEmpty,
      suspended: controller.suspended,
      failed: controller.error != null,
      hasSettings: controller.settings?.choices.isNotEmpty ?? false,
      taskKey: selection == null
          ? ''
          : '${selection.cwd}|${selection.sessionId}|${selection.taskTitle}',
    );
  }

  void _listen(TaskEntry entry) {
    late final VoidCallback listener;
    listener = () {
      if (_closed) return;
      final before = _summaries[entry.id];
      final after = summaryOf(entry.controller);
      _summaries[entry.id] = after;
      // The registry speaks up when a tab, a badge or the status bar has to
      // change. Transcript content is observed by the conversation and the
      // panels themselves; forwarding every text delta through the registry
      // rebuilds the whole workbench for each streamed chunk.
      if (before != after) notifyListeners();
      _syncApprovalActivity();
    };
    _listeners[entry.id] = listener;
    entry.controller.addListener(listener);
  }

  void _unlisten(TaskEntry entry) {
    entry.controller.removeListener(_listeners.remove(entry.id) ?? () {});
    entry.controller.onApprovalsChanged = null;
  }

  /// Shows every request that waits for the user, over every open task.
  void _syncApprovalActivity() {
    final waiting = [
      for (final entry in _tasks)
        if (entry.controller.pendingApprovals.isNotEmpty) entry,
    ];
    var count = 0;
    for (final entry in waiting) {
      count += entry.controller.pendingApprovals.length;
    }
    if (count == _approvalsShown) return;
    _approvalsShown = count;
    if (waiting.isEmpty) {
      unawaited(LiveActivityService.clearApproval());
      return;
    }
    final strings = AppStrings.current;
    unawaited(
      LiveActivityService.showApproval(
        session: waiting
            .map((entry) => entry.controller.app.name)
            .toSet()
            .join(', '),
        title: strings.t('liveActivity.title'),
        // Tool titles can contain commands or prompt text; keep the lock
        // screen generic and only show the pending count.
        tool: strings.t('acp.tool'),
        detail: count == 1
            ? strings.t('liveActivity.detailOne')
            : strings.t('liveActivity.detailMany', args: {'count': count}),
        count: count,
      ),
    );
  }

  /// Whose host pool an app's sessions come from.
  static String agentIdOf(MiniApp app) {
    final spec = app.acp;
    final bridge = BridgeAgent.forTransport(spec?.transport);
    return bridge?.id ?? spec?.transport.name ?? app.id;
  }
}

/// A file's change, shown in a tab of its own.
class DiffTab implements TaskTab {
  const DiffTab({required this.id, required this.taskId, required this.file});

  @override
  final String id;

  /// The task whose change it is: the tab goes when the task does.
  @override
  final String taskId;
  final WorkspaceFileChange file;

  @override
  String get path => file.path;
}

/// A file of a task's workspace as it is on disk, shown in a tab of its own.
class FileTab implements TaskTab {
  const FileTab({required this.id, required this.taskId, required this.path});

  @override
  final String id;

  /// The task whose workspace the file is in: the tab goes when the task does.
  @override
  final String taskId;

  @override
  final String path;
}
