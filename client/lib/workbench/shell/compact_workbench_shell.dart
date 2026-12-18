import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../../models/workspace_selection.dart';
import '../agent_avatar.dart';
import '../../ui/app_background.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../../ui/design_tokens.dart';
import '../../ui/haptics.dart';
import '../chrome/sidebar.dart';
import '../chrome/all_agents_sidebar.dart';
import '../chrome/tab_state.dart';
import '../panes/changes_pane.dart';
import '../panes/files_pane.dart';
import '../panes/output_pane.dart';
import '../panes/plan_pane.dart';
import '../panes/subagents_pane.dart';
import '../task_controller.dart';
import '../task_registry.dart';
import '../views/composer.dart';
import '../views/task_settings_view.dart' show hasSettings;
import '../views/file_change_view.dart';
import '../views/file_view.dart';
import '../workbench_actions.dart';
import '../workbench_controller.dart';
import '../workspace_change.dart';
import 'task_view.dart';

/// Where the panel above the composer stands: closed to its tabs, halfway
/// up, or nearly to the top.
enum _Snap { closed, half, full }

/// How tall the panel is at each place it can stand.
typedef _Heights = ({double closed, double half, double full});

/// The workbench on a phone.
///
/// The task in front fills the screen. Above the composer a panel holds the
/// task's changes, output, subagents, plan and the files of its workspace:
/// it can be pulled up and lets go at three heights, and it gets out of the
/// way of the keyboard. A change, or a file, opens over everything but the
/// composer, so the agent stays reachable.
class CompactWorkbenchShell extends StatefulWidget {
  const CompactWorkbenchShell({
    super.key,
    required this.workbench,
    required this.actions,
    required this.resources,
  });

  final WorkbenchController workbench;
  final WorkbenchActions actions;
  final TranscriptResources resources;

  @override
  State<CompactWorkbenchShell> createState() => _CompactWorkbenchShellState();
}

class _CompactWorkbenchShellState extends State<CompactWorkbenchShell> {
  static const _changes = 'changes';
  static const _output = 'output';
  static const _subagents = 'subagents';
  static const _plan = 'plan';
  static const _files = 'files';

  /// The panel's row of tabs, which is also what it is dragged by.
  static const _handle = 44.0;

  String _pane = _changes;
  _Snap _snap = _Snap.closed;

  /// The file that covers the screen, by path, and the task it was opened
  /// from: it goes when another task comes in front.
  String? _filePath;
  String? _fileOfTask;

  /// Where the panel is while it is being dragged.
  double? _dragHeight;

  /// The file whose change covers the screen, by path.
  String? _diffPath;

  WorkbenchController get _workbench => widget.workbench;

  /// The heights the panel can stand at in a main area [room] tall.
  _Heights _heights(double room) {
    final half = math.max(_handle, room * 0.5);
    return (closed: _handle, half: half, full: math.max(half, room - 88));
  }

  double _heightOf(_Snap snap, _Heights h) => switch (snap) {
    _Snap.closed => h.closed,
    _Snap.half => h.half,
    _Snap.full => h.full,
  };

  void _dragged(double delta, double room) {
    final heights = _heights(room);
    final base = _dragHeight ?? _heightOf(_snap, heights);
    setState(() {
      _dragHeight = (base - delta).clamp(heights.closed, heights.full);
    });
  }

  /// Lets go: the panel settles where it is nearest, or one place further
  /// when it was flung.
  void _settled(double velocity, double room) {
    final heights = _heights(room);
    final at = _dragHeight ?? _heightOf(_snap, heights);
    var target = _Snap.closed;
    for (final snap in [_Snap.half, _Snap.full]) {
      if ((at - _heightOf(snap, heights)).abs() <
          (at - _heightOf(target, heights)).abs()) {
        target = snap;
      }
    }
    if (velocity < -500 && target != _Snap.full) {
      target = _Snap.values[target.index + 1];
    }
    if (velocity > 500 && target != _Snap.closed) {
      target = _Snap.values[target.index - 1];
    }
    if (_dragHeight == null && target == _snap) return;
    unawaited(Haptics.tap());
    setState(() {
      _snap = target;
      _dragHeight = null;
    });
  }

  void _pickPane(String pane) {
    setState(() {
      _pane = pane;
      // Choosing from the closed row is asking to see it.
      if (_snap == _Snap.closed) _snap = _Snap.half;
    });
  }

  void _toggle(double room) {
    unawaited(Haptics.tap());
    setState(() {
      _snap = switch (_snap) {
        _Snap.closed => _Snap.half,
        _Snap.half => _Snap.full,
        _Snap.full => _Snap.closed,
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _workbench,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final s = AppStrings.current;
    final task = _workbench.activeTask;
    final agent = _workbench.sidebarAgent;
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      backgroundColor: Colors.transparent,
      drawer: _workbench.agents.isEmpty
          ? null
          : Drawer(
              width: math.min(320.0, MediaQuery.sizeOf(context).width * 0.86),
              backgroundColor: panelColor(context),
              child: Builder(
                builder: (context) => _drawer(context, agent, task, s),
              ),
            ),
      body: AppBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _TaskBar(
                task: task,
                onSwitch: () => _showTaskSwitcher(context, s),
                onStop: task == null ? null : () => task.controller.stop(),
                onNewTask: _workbench.newTaskAgent == null
                    ? null
                    : () => widget.actions.newTask(_workbench.newTaskAgent!),
                onUsage: widget.actions.showUsage,
                onSettings:
                    task != null && hasSettings(task.controller.settings)
                    ? () => widget.actions.showSettings(task)
                    : null,
                onHome: widget.actions.goHome,
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final room = constraints.maxHeight;
                    final controller = task?.controller;
                    if (task?.id != _fileOfTask) {
                      _filePath = null;
                      _fileOfTask = task?.id;
                    }
                    final filePath = _filePath;
                    final Widget main;
                    if (controller == null) {
                      main = WorkbenchEmpty(
                        agents: _workbench.agents,
                        onNewTask: agent == null
                            ? () {}
                            : () => widget.actions.newTask(agent),
                        onAgent: (app) => widget.actions.newTask(app),
                      );
                    } else {
                      main = Column(
                        children: [
                          Expanded(
                            child: conversationFor(
                              task!,
                              resources: widget.resources,
                              actions: widget.actions,
                              wide: false,
                              composer: false,
                              overlays: const (plan: true, subagents: true),
                            ),
                          ),
                          if (!keyboardUp)
                            ListenableBuilder(
                              listenable: task.controller.workspaceChanges,
                              builder: (context, _) =>
                                  _panel(context, room, task),
                            ),
                        ],
                      );
                    }
                    return Stack(
                      children: [
                        Positioned.fill(child: main),
                        if (controller != null)
                          Positioned.fill(
                            child: ListenableBuilder(
                              listenable: controller.workspaceChanges,
                              builder: (context, _) {
                                final diff = _diffOf(controller);
                                return Stack(
                                  children: [
                                    if (filePath case final path?)
                                      Positioned.fill(
                                        child: FileView(
                                          key: ValueKey('file-$path'),
                                          folder: _workbench.folderOf(task!),
                                          path: path,
                                          files: _workbench.files,
                                          change: _changed(controller, path),
                                          onOpenChange: () =>
                                              setState(() => _diffPath = path),
                                          onClose: () =>
                                              setState(() => _filePath = null),
                                        ),
                                      ),
                                    if (diff != null)
                                      Positioned.fill(
                                        child: ColoredBox(
                                          color: editorColor(context),
                                          child: FileDiffView(
                                            key: ValueKey(diff.path),
                                            file: diff,
                                            onClose: () => setState(
                                              () => _diffPath = null,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              if (task != null)
                TaskComposer(
                  controller: task.controller,
                  input: widget.resources.draftFor(task.id),
                  compact: MediaQuery.sizeOf(context).height < 700,
                  // The settings open on their own here: there is no bar
                  // beside the conversation to show them in.
                  onSettings: () => widget.actions.showSettings(task),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The panel's body, with the row of tabs it is dragged by.
  Widget _panel(BuildContext context, double room, TaskEntry task) {
    final s = AppStrings.current;
    final heights = _heights(room);
    final height = _dragHeight ?? _heightOf(_snap, heights);
    final controller = task.controller;
    final files = controller.workspaceSnapshot.files;
    final filePath = _filePath;
    final operations = controller.operations;
    final subagents = controller.subagents.items;
    final plan = controller.workspaceSnapshot.plan;
    final tabs = [
      PanelTab(
        id: _changes,
        label: s.t('workspace.changes'),
        icon: Icons.difference_outlined,
        count: files.length,
      ),
      PanelTab(
        id: _output,
        label: s.t('workbench.output'),
        icon: Icons.terminal_rounded,
        count: operations.length,
      ),
      PanelTab(
        id: _subagents,
        label: s.t('subagent.list'),
        icon: Icons.groups_outlined,
        count: subagents.length,
      ),
      PanelTab(
        id: _plan,
        label: s.t('workspace.plan'),
        icon: Icons.route_outlined,
        count: plan.length,
      ),
      PanelTab(
        id: _files,
        label: s.t('workbench.files'),
        icon: Icons.folder_outlined,
      ),
    ];
    final open = _snap != _Snap.closed;
    return AnimatedContainer(
      duration: _dragHeight == null ? Durations.medium2 : Duration.zero,
      curve: Curves.easeOutCubic,
      height: height,
      child: PanelFrame(
        top: true,
        header: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (details) => _dragged(details.delta.dy, room),
          onVerticalDragEnd: (details) =>
              _settled(details.primaryVelocity ?? 0, room),
          onVerticalDragCancel: () => setState(() => _dragHeight = null),
          child: Row(
            children: [
              Expanded(
                child: PanelTabs(
                  tabs: tabs,
                  selectedId: _pane,
                  height: _handle,
                  onSelected: _pickPane,
                ),
              ),
              IconButton(
                tooltip: AppStrings.current.t(
                  open ? 'workbench.collapsePanel' : 'workbench.expandPanel',
                ),
                onPressed: () => _toggle(room),
                icon: Icon(switch (_snap) {
                  _Snap.closed => Icons.keyboard_arrow_up_rounded,
                  _Snap.half => Icons.keyboard_arrow_up_rounded,
                  _Snap.full => Icons.keyboard_arrow_down_rounded,
                }, size: 22),
                constraints: const BoxConstraints.tightFor(
                  width: _handle,
                  height: _handle,
                ),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        child: ColoredBox(
          color: editorColor(context),
          child: switch (_pane) {
            _changes => ChangesPane(
              files: files,
              onOpenFile: (file) => setState(() => _diffPath = file.path),
            ),
            _output => OutputPane(operations: operations),
            _subagents => SubagentsPane(
              subagents: subagents,
              focusedId: controller.focusedSubagentId,
              focusRevision: controller.focusRevision,
            ),
            _plan => PlanPane(plan: plan, plans: controller.planItems),
            _files => FilesPane(
              files: _workbench.files,
              folder: _workbench.folderOf(task),
              changed: {for (final file in files) file.path: file},
              activePath: filePath,
              onOpenFile: (path, {beside = false}) =>
                  setState(() => _filePath = path),
              onOpenChange: (path) => setState(() => _diffPath = path),
            ),
            _ => const SizedBox.shrink(),
          },
        ),
      ),
    );
  }

  /// The task's latest change to the file at [path], when it made one.
  WorkspaceFileChange? _changed(TaskController? controller, String path) {
    for (final file in controller?.workspaceSnapshot.files ?? const []) {
      if (file.path == path) return file;
    }
    return null;
  }

  /// The change shown over the screen: the task's latest for that file.
  WorkspaceFileChange? _diffOf(TaskController? controller) {
    final path = _diffPath;
    if (path == null || controller == null) return null;
    for (final file in controller.workspaceSnapshot.files) {
      if (file.path == path) return file;
    }
    return null;
  }

  Widget _drawer(
    BuildContext context,
    MiniApp? agent,
    TaskEntry? task,
    AppStrings s,
  ) {
    final actions = widget.actions;
    final sameAgent = task?.controller.app.id == agent?.id;
    void close() => Navigator.of(context).pop();
    if (agent == null) {
      return SafeArea(
        child: AllAgentsSidebar(
          agents: _workbench.agents,
          tasks: _workbench.registry.tasks,
          activeTaskId: task?.id,
          onOpenTask: (entry) {
            close();
            actions.openTask(entry);
          },
          onSelectAgent: (selected) {
            close();
            _workbench.showInSidebar(selected);
            final open = _workbench.tasksOf(selected);
            if (open.isEmpty) {
              unawaited(actions.newTask(selected));
            } else {
              actions.openTask(open.first);
            }
          },
          onNewTask: () {
            close();
            final target = _workbench.newTaskAgent;
            if (target != null) unawaited(actions.newTask(target));
          },
        ),
      );
    }
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_workbench.agents.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
              child: Wrap(
                spacing: 6,
                children: [
                  for (final other in _workbench.agents)
                    Tooltip(
                      message: other.name,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppRadii.icon),
                        onTap: () => _workbench.showInSidebar(other),
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadii.icon),
                            border: Border.all(
                              color: other.id == agent.id
                                  ? AppColors.cyan
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: AgentAvatar(agent: other, size: 30),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Expanded(
            child: WorkbenchSidebar(
              agent: agent,
              openTasks: _workbench.tasksOf(agent),
              activeTaskId: sameAgent ? task?.id : null,
              selection: sameAgent ? task?.controller.selection : null,
              index: _workbench.indexFor(agent),
              loading: _workbench.indexLoading(agent),
              onNewTask: () {
                close();
                unawaited(actions.newTask(agent));
              },
              onOpenTask: (entry) {
                close();
                actions.openTask(entry);
              },
              onSelectWorkspace: (workspace) {
                close();
                unawaited(
                  actions.select(
                    agent,
                    WorkspaceSelection(
                      cwd: workspace.cwd,
                      workspaceName: workspace.name,
                    ),
                  ),
                );
              },
              onSelectTask: (workspace, info) {
                close();
                unawaited(
                  actions.select(
                    agent,
                    WorkspaceSelection(
                      cwd: workspace.cwd,
                      workspaceName: workspace.name,
                      sessionId: info.id,
                      taskTitle: info.title,
                    ),
                  ),
                );
              },
              onPickWorkspace: () {
                close();
                unawaited(actions.pickWorkspace(agent));
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: SidebarRow(
              icon: Icons.home_outlined,
              label: s.t('sidebar.backHome'),
              onTap: () {
                close();
                actions.goHome();
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Every open task, to put another one in front, and a way to start one.
  Future<void> _showTaskSwitcher(BuildContext context, AppStrings s) async {
    final workbench = _workbench;
    final actions = widget.actions;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: workbench,
          builder: (context, _) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            children: [
              for (final entry in workbench.registry.tasks)
                OpenTaskRow(
                  key: ValueKey('switch-${entry.id}'),
                  entry: entry,
                  active: entry.id == workbench.activeTask?.id,
                  onTap: () {
                    Navigator.of(context).pop();
                    actions.openTask(entry);
                  },
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(context).pop();
                    final target = workbench.newTaskAgent;
                    if (target != null) unawaited(actions.newTask(target));
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(s.t('sidebar.newTask')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bar over the task: the way to every task, which one this is, how it is
/// doing, and a way to stop it.
class _TaskBar extends StatelessWidget {
  const _TaskBar({
    required this.task,
    required this.onSwitch,
    required this.onStop,
    required this.onNewTask,
    required this.onUsage,
    required this.onSettings,
    required this.onHome,
  });

  final TaskEntry? task;

  final VoidCallback onSwitch;
  final VoidCallback? onStop;
  final VoidCallback? onNewTask;
  final VoidCallback onUsage;

  /// Shows the model and settings of the task; null while it has none.
  final VoidCallback? onSettings;
  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final task = this.task;
    final controller = task?.controller;
    final state = controller == null ? TabState.idle : tabStateOf(controller);
    final shown = tabStateLabel(context, state);
    return Material(
      color: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
        child: Row(
          children: [
            IconButton(
              tooltip: s.t('workbench.menu'),
              onPressed: () => Scaffold.maybeOf(context)?.openDrawer(),
              icon: const Icon(Icons.menu_rounded),
            ),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadii.tile),
                onTap: onSwitch,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      if (task != null)
                        AgentAvatar(agent: controller!.app, size: 24),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          task?.title ?? s.t('workbench.noTasks'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.expand_more_rounded,
                        size: 20,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.55,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 20,
              child: Center(
                child: shown.spinning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : Tooltip(
                        message: shown.label,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: shown.color,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
              ),
            ),
            if (controller?.busy ?? false)
              IconButton(
                tooltip: s.t('common.stop'),
                onPressed: onStop,
                icon: const Icon(Icons.stop_circle_rounded, size: 24),
              ),
            PopupMenuButton<String>(
              tooltip: s.t('common.more'),
              onSelected: (picked) {
                if (picked == 'new') onNewTask?.call();
                if (picked == 'settings') onSettings?.call();
                if (picked == 'usage') onUsage();
                if (picked == 'home') onHome();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'new',
                  child: Text(s.t('sidebar.newTask')),
                ),
                if (onSettings != null)
                  PopupMenuItem(
                    value: 'settings',
                    child: Text(s.t('workbench.settingsTitle')),
                  ),
                PopupMenuItem(value: 'usage', child: Text(s.t('usage.title'))),
                PopupMenuItem(
                  value: 'home',
                  child: Text(s.t('sidebar.backHome')),
                ),
              ],
              icon: const Icon(Icons.more_horiz_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
