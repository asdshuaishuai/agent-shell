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
import 'workspace_files.dart';

export 'task_registry.dart' show DiffTab, FileTab;

/// What the workbench has open and how it is arranged.
///
/// It holds no widget. The shells read it and ask it to change; whatever
/// needs the user's answer first (which workspace, whether to stop a running
/// task) stays with the page.
///
/// One tab is in front. Where the window is wide enough, a second one is
/// shown beside it; the pane the user was in last is the one the workbench
/// talks about: its panels, its status line and its commands.
///
/// Beside the tabs of tasks there are tabs that belong to a task: a change it
/// made to a file, or a file of its workspace as it is on disk.
class WorkbenchController extends ChangeNotifier {
  WorkbenchController({
    this.agents = const [],
    TaskRegistry? registry,
    LayoutStore? layoutStore,
    RecentTasksStore? recentStore,
    WorkspaceFilesStore? filesStore,
  }) : registry = registry ?? TaskRegistry(),
       layoutStore = layoutStore ?? LayoutStore.inMemory(),
       recentStore = recentStore ?? RecentTasksStore.inMemory(),
       files = filesStore ?? WorkspaceFilesStore() {
    _ownsRecent = recentStore == null;
    _ownsFiles = filesStore == null;
    this.registry.addListener(_onRegistryChanged);
    this.layoutStore.addListener(_notify);
  }

  /// The agents a task can be started of, as the activity bar lists them.
  final List<MiniApp> agents;
  final TaskRegistry registry;
  final LayoutStore layoutStore;

  /// The tasks the user had in front of them, as the start page lists them.
  final RecentTasksStore recentStore;

  /// The files of the workspaces in view, as far as they were read.
  final WorkspaceFilesStore files;

  /// Whether [recentStore] and [files] were made here, and are this one's to
  /// let go of.
  late bool _ownsRecent;
  late bool _ownsFiles;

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
    _activeTaskTabId = null;
    showInSidebar(entry.controller.app);
    registry.activate(entry.id);
    _tellTheRegistry();
    // In front already, under a change: nothing else says the change gave way.
    if (wasInFront is TaskTab && registry.active == entry) _notify();
  }

  /// The workspace [task] works in, when it is known: where its files are
  /// read from.
  WorkspaceFolder? folderOf(TaskEntry task) {
    final cwd = task.controller.selection?.cwd;
    if (cwd == null || cwd.isEmpty) return null;
    return WorkspaceFolder(app: task.controller.app, cwd: cwd);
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

  /// The sidebar selection that shows every agent's open tasks together.
  static const allAgentsId = '__all_agents__';

  /// Whether the sidebar is the cross-agent task overview.
  bool get showsAllAgents => _sidebarAgentId == allAgentsId;

  /// The agent whose workspaces and tasks the sidebar shows: the one picked
  /// last, else the agent of the task in front, else the first there is.
  MiniApp? get sidebarAgent {
    if (showsAllAgents) return null;
    final wanted = _sidebarAgentId;
    if (wanted != null) {
      for (final agent in agents) {
        if (agent.id == wanted) return agent;
      }
    }
    return registry.active?.controller.app ??
        (agents.isEmpty ? null : agents.first);
  }

  /// Whether the sidebar shows the files of the workspace at hand, rather
  /// than an agent's tasks.
  bool get filesInSidebar => layout.sidebarView == 'files';

  /// Shows the workspaces and tasks of [app] in the sidebar.
  void showInSidebar(MiniApp app) {
    if (_sidebarAgentId == app.id) return;
    _sidebarAgentId = app.id;
    _notify();
  }

  /// Shows every agent's open tasks in the sidebar, grouped by what needs
  /// attention. This is the default desktop view when several agents exist.
  void showAllInSidebar() {
    if (_sidebarAgentId == allAgentsId && !filesInSidebar) return;
    _sidebarAgentId = allAgentsId;
    if (filesInSidebar) {
      setLayout((current) => current.copyWith(sidebarView: 'tasks'));
    } else {
      _notify();
    }
  }

  /// The agent a new task should use when the sidebar has no single filter.
  MiniApp? get newTaskAgent =>
      sidebarAgent ??
      registry.active?.controller.app ??
      (agents.isEmpty ? null : agents.first);

  /// Asks for the tasks of [app] in the sidebar, where it was showing the
  /// files of a workspace. Putting a task in front does not: the files stay
  /// where the user left them.
  void showTasksInSidebar(MiniApp app) {
    showInSidebar(app);
    if (filesInSidebar) {
      setLayout((current) => current.copyWith(sidebarView: 'tasks'));
    }
  }

  /// Shows the files of the workspace at hand in the sidebar, and the sidebar
  /// with them.
  void showFilesInSidebar() => setLayout(
    (current) => current.copyWith(sidebarOpen: true, sidebarView: 'files'),
  );

  // ---------------------------------------------------------------------------
  // What the agents remember

  final Map<String, AgentWorkspaceIndex> _indexes = {};
  final Set<String> _loading = {};
  final Map<String, Future<AgentWorkspaceIndex?>> _pending = {};
  final Map<String, ({TaskEntry entry, VoidCallback listener})>
  _workspaceListeners = {};
  final Map<WorkspaceFolder, Timer> _fileRefreshTimers = {};
  final Map<String, String> _catalogKeys = {};
  final Map<String, bool> _busyStates = {};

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
  // Tabs of a task

  /// The changes and the files opened from the tasks, as they were opened.
  final List<TaskTab> _taskTabs = [];
  String? _activeTaskTabId;
  int _diffsCreated = 0;
  int _filesCreated = 0;

  /// The changes opened from the tasks.
  List<DiffTab> get diffTabs => List.unmodifiable([
    for (final tab in _taskTabs)
      if (tab is DiffTab) tab,
  ]);

  /// The tabs in their order: each task, then the tabs opened from it.
  List<WorkbenchTab> get tabs => [
    for (final entry in registry.tasks) ...[
      entry,
      for (final tab in _taskTabs)
        if (tab.taskId == entry.id) tab,
    ],
  ];

  /// The tab in front: a task's change or file when one is shown, else the
  /// task.
  WorkbenchTab? get activeTab => activeTaskTab ?? activeTask;

  /// The task's change or file in front, when one is.
  TaskTab? get activeTaskTab {
    final id = _activeTaskTabId;
    if (id == null) return null;
    for (final tab in _taskTabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  /// The change in front, when one is.
  DiffTab? get activeDiff {
    final tab = activeTaskTab;
    return tab is DiffTab ? tab : null;
  }

  /// The task a tab belongs to: the tab itself, or the task whose change or
  /// file it shows.
  TaskEntry? taskOf(WorkbenchTab? tab) => switch (tab) {
    TaskEntry() => tab,
    TaskTab() => registry.byId(tab.taskId),
    null => null,
  };

  /// The task of the tab in front.
  TaskEntry? get frontTask => taskOf(activeTab);

  /// Puts [tab] in front.
  void activateTab(WorkbenchTab tab) {
    switch (tab) {
      case TaskEntry():
        activateTask(tab);
      case TaskTab():
        _activate(tab);
    }
  }

  /// Shows how [task] changed [file] in a tab of its own, and puts that tab
  /// in front, or [beside] what is in front. The same file is one tab, with
  /// its latest change.
  void openDiff(
    TaskEntry task,
    WorkspaceFileChange file, {
    bool beside = false,
  }) => _open(
    DiffTab(id: 'diff-${++_diffsCreated}', taskId: task.id, file: file),
    beside: beside,
  );

  /// Shows the file at [path] of [task]'s workspace in a tab of its own, as
  /// it is on disk, and puts that tab in front, or [beside] what is in
  /// front. The same file of a task is one tab.
  void openFile(TaskEntry task, String path, {bool beside = false}) => _open(
    FileTab(id: 'file-${++_filesCreated}', taskId: task.id, path: path),
    beside: beside,
  );

  void _open(TaskTab tab, {required bool beside}) {
    // A change and the file it is a change to are two tabs.
    final index = _taskTabs.indexWhere(
      (other) =>
          other.runtimeType == tab.runtimeType &&
          other.taskId == tab.taskId &&
          other.path == tab.path,
    );
    if (index < 0) {
      // Right after its task's, where the eye already is.
      final last = _taskTabs.lastIndexWhere(
        (other) => other.taskId == tab.taskId,
      );
      _taskTabs.insert(last < 0 ? _taskTabs.length : last + 1, tab);
    } else {
      // Opened already: a change shows its latest, a file is the file it was.
      final known = _taskTabs[index];
      tab = switch ((known, tab)) {
        (DiffTab old, DiffTab fresh) => DiffTab(
          id: old.id,
          taskId: old.taskId,
          file: fresh.file,
        ),
        _ => known,
      };
      _taskTabs[index] = tab;
    }
    if (beside) {
      if (tab.id != _splitId) showBeside(tab);
    } else if (_activeTaskTabId == tab.id) {
      // In front already; told again, since what it shows may be newer.
      _notify();
    } else {
      _activate(tab);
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

  /// Puts a task's change or file in front.
  void _activate(TaskTab tab) {
    if (_activeTaskTabId == tab.id) return;
    // One shown beside takes the place in front; what was in front goes
    // beside it.
    if (tab.id == _splitId) _splitId = activeTab?.id;
    _splitCurrent = false;
    _activeTaskTabId = tab.id;
    _tellTheRegistry();
    _notify();
  }

  /// Closes the tab [id] of a task: a change, or a file.
  void closeTab(String id) {
    final wasActive = _activeTaskTabId == id;
    final index = _taskTabs.indexWhere((tab) => tab.id == id);
    if (index < 0) return;
    _taskTabs.removeAt(index);
    if (wasActive) _activeTaskTabId = null;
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
    for (final tab in _taskTabs) {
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

  /// What opening the pane beside shows: the conversation of the task whose
  /// change or file is in front, else the task used before the one in front,
  /// else a change or file of the task in front.
  WorkbenchTab? get splitCandidate {
    final front = activeTab;
    if (front == null) return null;
    if (front is TaskTab) return registry.byId(front.taskId);
    TaskEntry? latest;
    for (final entry in registry.tasks) {
      if (entry.id == front.id) continue;
      if (latest == null || entry.lastUsed.isAfter(latest.lastUsed)) {
        latest = entry;
      }
    }
    if (latest != null) return latest;
    for (final tab in _taskTabs.reversed) {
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
  /// gives way first. A change or a file beside is no conversation: nothing
  /// there needs its task's session.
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
  /// which tasks are open: their tabs and files, and tasks that finished
  /// connecting.
  void _onRegistryChanged() {
    final open = {for (final entry in registry.tasks) entry.id};
    _syncWorkspaceListeners(open);
    _syncCatalogStates(open);
    _taskTabs.removeWhere((tab) => !open.contains(tab.taskId));
    final active = _activeTaskTabId;
    if (active != null && !_taskTabs.any((tab) => tab.id == active)) {
      _activeTaskTabId = null;
    }
    // What was read of a workspace no task works in any more is let go of.
    final atWork = {for (final entry in registry.tasks) ?folderOf(entry)};
    for (final folder in files.folders.toList()) {
      if (!atWork.contains(folder)) {
        _fileRefreshTimers.remove(folder)?.cancel();
        files.forget(folder);
      }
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

  void _syncWorkspaceListeners(Set<String> open) {
    for (final id in _workspaceListeners.keys.toList()) {
      if (open.contains(id)) continue;
      final saved = _workspaceListeners.remove(id)!;
      saved.entry.controller.workspaceChanges.removeListener(saved.listener);
    }
    for (final entry in registry.tasks) {
      if (_workspaceListeners.containsKey(entry.id)) continue;
      late final VoidCallback listener;
      listener = () => _scheduleFilesRefresh(entry);
      _workspaceListeners[entry.id] = (entry: entry, listener: listener);
      entry.controller.workspaceChanges.addListener(listener);
    }
  }

  void _scheduleFilesRefresh(TaskEntry entry) {
    final folder = folderOf(entry);
    if (folder == null || !files.folders.contains(folder)) return;
    _fileRefreshTimers.remove(folder)?.cancel();
    _fileRefreshTimers[folder] = Timer(const Duration(milliseconds: 250), () {
      _fileRefreshTimers.remove(folder);
      if (!_disposed && files.folders.contains(folder)) {
        unawaited(files.refresh(folder));
      }
    });
  }

  void _syncCatalogStates(Set<String> open) {
    _catalogKeys.removeWhere((id, _) => !open.contains(id));
    _busyStates.removeWhere((id, _) => !open.contains(id));
    for (final entry in registry.tasks) {
      final controller = entry.controller;
      final selection = controller.selection;
      final key = selection == null
          ? ''
          : '${selection.cwd}|${selection.sessionId}|${selection.taskTitle}';
      final previousKey = _catalogKeys[entry.id];
      final wasBusy = _busyStates[entry.id];
      final busy = controller.busy;
      _catalogKeys[entry.id] = key;
      _busyStates[entry.id] = busy;
      if (selection?.sessionId == null) continue;
      if (previousKey != key || (wasBusy == true && !busy)) {
        unawaited(loadIndex(controller.app));
      }
    }
  }

  final Map<String, bool> _connecting = {};

  /// Ends every task and writes the arrangement down; call once the page is
  /// gone.
  Future<void> close() async {
    // The task the user was at is the one to pick up next time.
    _remember();
    _detachWorkspaceListeners();
    await layoutStore.flush();
    await registry.closeAll();
  }

  void _detachWorkspaceListeners() {
    for (final saved in _workspaceListeners.values) {
      saved.entry.controller.workspaceChanges.removeListener(saved.listener);
    }
    _workspaceListeners.clear();
    for (final timer in _fileRefreshTimers.values) {
      timer.cancel();
    }
    _fileRefreshTimers.clear();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _detachWorkspaceListeners();
    registry.removeListener(_onRegistryChanged);
    layoutStore.removeListener(_notify);
    layoutStore.dispose();
    if (_ownsRecent) recentStore.dispose();
    if (_ownsFiles) files.dispose();
    super.dispose();
  }
}
