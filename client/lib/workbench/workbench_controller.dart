import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/mini_app.dart';
import '../services/agent_workspaces.dart';
import '../services/bridge_agents.dart';
import 'layout_store.dart';
import 'recent_tasks.dart';
import 'task_registry.dart';
import 'workspace_change.dart';

export 'task_registry.dart' show DiffTab;

/// What the workbench has open and how it is arranged.
///
/// It holds no widget. The shells read it and ask it to change; whatever
/// needs the user's answer first (which workspace, whether to stop a running
/// task) stays with the page.
class WorkbenchController extends ChangeNotifier {
  WorkbenchController({
    this.agents = const [],
    TaskRegistry? registry,
    LayoutStore? layoutStore,
    RecentTasksStore? recentStore,
  }) : registry = registry ?? TaskRegistry(),
       layoutStore = layoutStore ?? LayoutStore.inMemory(),
       recentStore = recentStore ?? RecentTasksStore.inMemory() {
    _ownsRecent = recentStore == null;
    this.registry.addListener(_onRegistryChanged);
    this.layoutStore.addListener(_notify);
  }

  /// The agents a task can be started of, as the activity bar lists them.
  final List<MiniApp> agents;
  final TaskRegistry registry;
  final LayoutStore layoutStore;

  /// The tasks the user had in front of them, as the start page lists them.
  final RecentTasksStore recentStore;

  /// Whether [recentStore] was made here, and is this one's to let go of.
  late bool _ownsRecent;

  bool _disposed = false;

  WorkbenchLayout get layout => layoutStore.layout;

  /// Changes how the workbench is arranged. It is kept for the next time.
  void setLayout(WorkbenchLayout Function(WorkbenchLayout) change) =>
      layoutStore.update(change);

  // ---------------------------------------------------------------------------
  // Tasks

  TaskEntry? get activeTask => registry.active;

  List<TaskEntry> tasksOf(MiniApp app) => [
    for (final entry in registry.tasks)
      if (entry.controller.app.id == app.id) entry,
  ];

  /// Tasks of [app] that wait for the user.
  int waitingOf(MiniApp app) {
    var count = 0;
    for (final entry in tasksOf(app)) {
      if (entry.controller.pendingApprovals.isNotEmpty) count += 1;
    }
    return count;
  }

  /// Puts [entry] in front. A task that had given up its session gets it
  /// back, and the sidebar turns to its agent.
  void activateTask(TaskEntry entry) {
    _activeDiffId = null;
    showInSidebar(entry.controller.app);
    registry.activate(entry.id);
  }

  /// Tasks that wait for the user.
  int get waiting {
    var count = 0;
    for (final entry in registry.tasks) {
      if (entry.controller.pendingApprovals.isNotEmpty) count += 1;
    }
    return count;
  }

  /// The task that has waited for the user longest, when one does.
  TaskEntry? get firstWaiting {
    for (final entry in registry.tasks) {
      if (entry.controller.pendingApprovals.isNotEmpty) return entry;
    }
    return null;
  }

  /// Tasks that are running a turn or wait for the user. Leaving the
  /// workbench would cut them short.
  int get restlessTasks {
    var count = 0;
    for (final entry in registry.tasks) {
      final controller = entry.controller;
      if (controller.busy || controller.pendingApprovals.isNotEmpty) count += 1;
    }
    return count;
  }

  // ---------------------------------------------------------------------------
  // Sidebar

  String? _sidebarAgentId;

  /// The agent whose workspaces and tasks the sidebar shows: the one picked
  /// last, else the agent of the task in front, else the first there is.
  MiniApp? get sidebarAgent {
    final wanted = _sidebarAgentId;
    if (wanted != null) {
      for (final agent in agents) {
        if (agent.id == wanted) return agent;
      }
    }
    return registry.active?.controller.app ??
        (agents.isEmpty ? null : agents.first);
  }

  /// Shows the workspaces and tasks of [app] in the sidebar.
  void showInSidebar(MiniApp app) {
    if (_sidebarAgentId == app.id) return;
    _sidebarAgentId = app.id;
    _notify();
  }

  // ---------------------------------------------------------------------------
  // What the agents remember

  final Map<String, AgentWorkspaceIndex> _indexes = {};
  final Set<String> _loading = {};
  final Map<String, Future<AgentWorkspaceIndex?>> _pending = {};

  /// What the agent of [app] remembers, as far as it was read. Null while
  /// nothing was, or for an agent that has no workspaces.
  AgentWorkspaceIndex? indexFor(MiniApp app) => _indexes[app.id];

  bool indexLoading(MiniApp app) => _loading.contains(app.id);

  /// Asks the agent of [app] what it remembers: its workspaces, its tasks,
  /// and how many sessions it keeps alive. It asks again every time, since
  /// tasks are added as they go. What was read last stands while it is being
  /// asked, and when the agent does not answer; null when there never was
  /// anything, or the agent has no workspaces to speak of.
  Future<AgentWorkspaceIndex?> loadIndex(MiniApp app) {
    final running = _pending[app.id];
    if (running != null) return running;
    final spec = app.acp;
    final bridge = BridgeAgent.forTransport(spec?.transport);
    if (spec == null || bridge == null) return Future.value();
    final future = _fetchIndex(app);
    _pending[app.id] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_pending[app.id], future)) _pending.remove(app.id);
      }),
    );
    return future;
  }

  Future<AgentWorkspaceIndex?> _fetchIndex(MiniApp app) async {
    final spec = app.acp!;
    _loading.add(app.id);
    _notify();
    try {
      final index = await AgentWorkspaceClient.fetch(
        spec.target,
        agent: BridgeAgent.forTransport(spec.transport)!.id,
      );
      if (_disposed) return index;
      _indexes[app.id] = index;
      registry.noteMaxHosts(TaskRegistry.agentIdOf(app), index.maxHosts);
      return index;
    } on Object {
      // An older bridge without /workspaces, or one that is not answering:
      // the last reading stands.
      return _indexes[app.id];
    } finally {
      _loading.remove(app.id);
      _notify();
    }
  }

  // ---------------------------------------------------------------------------
  // Diff tabs

  final List<DiffTab> _diffTabs = [];
  String? _activeDiffId;
  int _diffsCreated = 0;

  List<DiffTab> get diffTabs => List.unmodifiable(_diffTabs);

  /// The tabs in their order: each task, then the changes opened from it.
  List<WorkbenchTab> get tabs => [
    for (final entry in registry.tasks) ...[
      entry,
      for (final tab in _diffTabs)
        if (tab.taskId == entry.id) tab,
    ],
  ];

  /// The tab in front: a change when one is shown, else the task.
  WorkbenchTab? get activeTab => activeDiff ?? activeTask;

  /// Puts [tab] in front.
  void activateTab(WorkbenchTab tab) {
    switch (tab) {
      case TaskEntry():
        activateTask(tab);
      case DiffTab():
        activateDiff(tab.id);
    }
  }

  DiffTab? get activeDiff {
    final id = _activeDiffId;
    if (id == null) return null;
    for (final tab in _diffTabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  /// Shows how [task] changed [file] in a tab of its own, and puts that tab
  /// in front. The same file is one tab, with its latest change.
  void openDiff(TaskEntry task, WorkspaceFileChange file) {
    for (var i = 0; i < _diffTabs.length; i++) {
      final tab = _diffTabs[i];
      if (tab.taskId != task.id || tab.file.path != file.path) continue;
      _diffTabs[i] = DiffTab(id: tab.id, taskId: tab.taskId, file: file);
      _activeDiffId = tab.id;
      _notify();
      return;
    }
    final tab = DiffTab(
      id: 'diff-${++_diffsCreated}',
      taskId: task.id,
      file: file,
    );
    // Right after its task, where the eye already is.
    var at = _diffTabs.length;
    for (var i = 0; i < _diffTabs.length; i++) {
      if (_diffTabs[i].taskId == task.id) at = i + 1;
    }
    _diffTabs.insert(at, tab);
    _activeDiffId = tab.id;
    _notify();
  }

  /// The change [tab] shows: the task's latest for that file, or what the tab
  /// opened with once the task is gone from under it.
  WorkspaceFileChange fileOf(DiffTab tab) {
    for (final entry in registry.tasks) {
      if (entry.id != tab.taskId) continue;
      for (final file in entry.controller.workspaceSnapshot.files) {
        if (file.path == tab.file.path) return file;
      }
    }
    return tab.file;
  }

  void activateDiff(String id) {
    if (_activeDiffId == id) return;
    _activeDiffId = id;
    _notify();
  }

  void closeDiff(String id) {
    final wasActive = _activeDiffId == id;
    final index = _diffTabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return;
    _diffTabs.removeAt(index);
    _activeDiffId = wasActive ? null : _activeDiffId;
    _notify();
  }

  // ---------------------------------------------------------------------------

  /// The task last put down as recent, and how it read then.
  TaskEntry? _recentTask;
  String? _recentRead;

  /// Puts the task in front first among the recent tasks once it is known
  /// where it lives, and again when what is known of it changes.
  void _remember() {
    final entry = registry.active;
    if (entry == null) return;
    final selection = entry.controller.selection;
    final read = selection == null
        // Nothing is known of where the task lives yet.
        ? ''
        : '${selection.cwd}|${selection.sessionId}|${selection.taskTitle}';
    if (read.isEmpty) return;
    if (identical(entry, _recentTask) && read == _recentRead) return;
    _recentTask = entry;
    _recentRead = read;
    final app = entry.controller.app;
    recentStore.touch(
      RecentTask(
        agentId: app.id,
        agentName: app.name,
        cwd: selection?.cwd ?? '',
        workspaceName: selection?.workspaceName ?? '',
        sessionId: selection?.sessionId,
        title: entry.title,
        lastUsed: entry.lastUsed,
      ),
    );
  }

  /// Lets the registry's change be this one's, and keeps what depends on
  /// which tasks are open: diff tabs, and tasks that finished connecting.
  void _onRegistryChanged() {
    final open = {for (final entry in registry.tasks) entry.id};
    _diffTabs.removeWhere((tab) => !open.contains(tab.taskId));
    final active = _activeDiffId;
    if (active != null && !_diffTabs.any((tab) => tab.id == active)) {
      _activeDiffId = null;
    }
    for (final entry in registry.tasks) {
      final connecting = entry.controller.connecting;
      if (_connecting[entry.id] == connecting) continue;
      _connecting[entry.id] = connecting;
      // A new task joins the agent's catalog with its first turn; read again.
      if (!connecting && entry.controller.session != null) {
        unawaited(loadIndex(entry.controller.app));
      }
    }
    _connecting.removeWhere((id, _) => !open.contains(id));
    _remember();
    _notify();
  }

  final Map<String, bool> _connecting = {};

  /// Ends every task and writes the arrangement down; call once the page is
  /// gone.
  Future<void> close() async {
    // The task in front is the one to pick up next time.
    _remember();
    await layoutStore.flush();
    await registry.closeAll();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    registry.removeListener(_onRegistryChanged);
    layoutStore.removeListener(_notify);
    layoutStore.dispose();
    if (_ownsRecent) recentStore.dispose();
    super.dispose();
  }
}
