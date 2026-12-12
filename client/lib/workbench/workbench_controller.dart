import 'dart:async';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';

import '../models/mini_app.dart';
import '../services/agent_workspaces.dart';
import '../services/bridge_agents.dart';
import '../ui/adaptive_layout.dart';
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
///
/// One tab is in front. Where the window is wide enough, a second one is
/// shown beside it; the pane the user was in last is the one the workbench
/// talks about: its panels, its status line and its commands.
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
  ///
  /// A task shown beside takes the place in front, and what was in front
  /// goes beside it.
  void activateTask(TaskEntry entry) {
    final wasInFront = activeTab;
    if (entry.id == _splitId) _splitId = wasInFront?.id;
    // Asked for from the tabs, the sidebar or the palette: the user is at the
    // pane in front, whatever pane they were in.
    _splitCurrent = false;
    _activeDiffId = null;
    showInSidebar(entry.controller.app);
    registry.activate(entry.id);
    _tellTheRegistry();
    // In front already, under a change: nothing else says the change gave way.
    if (wasInFront is DiffTab && registry.active == entry) _notify();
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

  /// The task a tab belongs to: the tab itself, or the task whose change it
  /// shows.
  TaskEntry? taskOf(WorkbenchTab? tab) => switch (tab) {
    TaskEntry() => tab,
    DiffTab() => registry.byId(tab.taskId),
    null => null,
  };

  /// The task of the tab in front.
  TaskEntry? get frontTask => taskOf(activeTab);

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
  /// in front, or [beside] what is in front. The same file is one tab, with
  /// its latest change.
  void openDiff(
    TaskEntry task,
    WorkspaceFileChange file, {
    bool beside = false,
  }) {
    DiffTab tab;
    // Right after its task, where the eye already is.
    var at = _diffTabs.length;
    for (var i = 0; i < _diffTabs.length; i++) {
      if (_diffTabs[i].taskId != task.id) continue;
      at = i + 1;
      if (_diffTabs[i].file.path != file.path) continue;
      _diffTabs[i] = DiffTab(id: _diffTabs[i].id, taskId: task.id, file: file);
      tab = _diffTabs[i];
      if (beside) {
        if (tab.id != _splitId) showBeside(tab);
      } else if (_activeDiffId == tab.id) {
        // In front already; told again, since what it shows may be newer.
        _notify();
      } else {
        activateDiff(tab.id);
      }
      return;
    }
    tab = DiffTab(id: 'diff-${++_diffsCreated}', taskId: task.id, file: file);
    _diffTabs.insert(at, tab);
    if (beside) {
      showBeside(tab);
    } else {
      activateDiff(tab.id);
    }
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
    // A change shown beside takes the place in front; what was in front goes
    // beside it.
    if (id == _splitId) _splitId = activeTab?.id;
    _splitCurrent = false;
    _activeDiffId = id;
    _tellTheRegistry();
    _notify();
  }

  void closeDiff(String id) {
    final wasActive = _activeDiffId == id;
    final index = _diffTabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return;
    _diffTabs.removeAt(index);
    _activeDiffId = wasActive ? null : _activeDiffId;
    _settleSplit();
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Side by side

  /// The tab shown beside the one in front, by id. It is kept while the pane
  /// is closed, so opening it again shows the same one.
  String? _splitId;
  bool _splitOpen = false;

  /// Whether the user was last in the pane beside.
  bool _splitCurrent = false;

  WorkbenchTab? _tabOf(String id) {
    final entry = registry.byId(id);
    if (entry != null) return entry;
    for (final tab in _diffTabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  /// The tab shown beside the one in front, when there still is one.
  WorkbenchTab? get splitTab {
    final id = _splitId;
    return id == null ? null : _tabOf(id);
  }

  /// Whether a tab is shown beside the one in front: one was asked for,
  /// there still is one, and the window is wide enough for both.
  bool splitShown(Size size) =>
      _splitOpen && splitTab != null && useSideBySide(size);

  /// What opening the pane beside shows: the conversation of a change that
  /// is in front, else the task used before the one in front, else a change
  /// of the task in front.
  WorkbenchTab? get splitCandidate {
    final front = activeTab;
    if (front == null) return null;
    if (front is DiffTab) return registry.byId(front.taskId);
    TaskEntry? latest;
    for (final entry in registry.tasks) {
      if (entry.id == front.id) continue;
      if (latest == null || entry.lastUsed.isAfter(latest.lastUsed)) {
        latest = entry;
      }
    }
    if (latest != null) return latest;
    for (final tab in _diffTabs.reversed) {
      if (tab.taskId == front.id) return tab;
    }
    return null;
  }

  /// The tab the user is at: the one beside, once they went into that pane,
  /// else the one in front. What is said and done around the workbench, its
  /// panels, its status line and its commands, is about it.
  WorkbenchTab? currentTab(Size size) =>
      splitShown(size) && _splitCurrent ? splitTab ?? activeTab : activeTab;

  TaskEntry? currentTask(Size size) => taskOf(currentTab(size));

  /// The same, as the workbench closes: the pane's width is of no account
  /// then.
  TaskEntry? get _taskAtHand =>
      _splitCurrent ? taskOf(splitTab) ?? frontTask : frontTask;

  /// Opens the pane beside, or closes it. Opened, it shows what was beside
  /// last when that still can be, else [splitCandidate].
  void toggleSplit(Size size) {
    if (splitShown(size)) {
      closeSplit();
      return;
    }
    final last = splitTab;
    final wanted = last != null && last.id != activeTab?.id
        ? last
        : splitCandidate;
    if (wanted != null) showBeside(wanted);
  }

  /// Shows [tab] beside the one in front. Asked for the one in front, what
  /// fits beside it goes there instead.
  void showBeside(WorkbenchTab tab) {
    if (tab.id == activeTab?.id) {
      final other = splitCandidate;
      if (other == null) return;
      tab = other;
    }
    _splitId = tab.id;
    _splitOpen = true;
    // Asked for from the tabs or the palette: the user is at the pane in
    // front, whatever pane they were in.
    _splitCurrent = false;
    final task = taskOf(tab);
    // A task that had given up its session gets it back, as one in front does.
    if (task != null && task.controller.suspended) {
      unawaited(task.controller.resume());
    }
    _tellTheRegistry();
    _notify();
  }

  /// Stops showing a tab beside the one in front. The pane the user is in is
  /// the one that stays: one they were in beside takes the place in front.
  void closeSplit() {
    if (!_splitOpen) return;
    final beside = splitTab;
    if (_splitCurrent && beside != null) activateTab(beside);
    _splitOpen = false;
    _splitCurrent = false;
    _tellTheRegistry();
    _notify();
  }

  /// Puts the tab beside in front, and what was in front beside it.
  void swapSplit() {
    if (splitTab case final beside?) activateTab(beside);
  }

  /// The user went into the pane beside, or back to the one in front.
  void useSplit(bool beside) {
    if (beside == _splitCurrent || (beside && splitTab == null)) return;
    _splitCurrent = beside;
    final task = beside ? taskOf(splitTab) : null;
    if (task != null) registry.touch(task.id);
    _remember();
    _notify();
  }

  /// Says which task is in sight beside the one in front, for which session
  /// gives way first. A change beside is no conversation: nothing there needs
  /// its task's session.
  void _tellTheRegistry() {
    registry.besideId = switch (splitTab) {
      TaskEntry() => splitTab!.id,
      _ => null,
    };
  }

  /// The pane beside shows nothing once its tab is gone, or is the one in
  /// front: then it takes the whole width.
  void _settleSplit() {
    final beside = splitTab;
    if (beside != null && beside.id != activeTab?.id) return;
    _splitId = null;
    _splitOpen = false;
    _splitCurrent = false;
    registry.besideId = null;
  }

  // ---------------------------------------------------------------------------

  /// The task last put down as recent, and how it read then.
  TaskEntry? _recentTask;
  String? _recentRead;

  /// Puts the task the user was at first among the recent tasks once it is
  /// known where it lives, and again when what is known of it changes.
  void _remember() {
    final entry = _taskAtHand;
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
    _settleSplit();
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
    // The task the user was at is the one to pick up next time.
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
