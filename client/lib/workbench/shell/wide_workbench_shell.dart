import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../../models/workspace_selection.dart';
import '../../services/bridge_agents.dart';
import '../../ui/adaptive_layout.dart';
import '../../ui/app_widgets.dart';
import '../chrome/activity_bar.dart';
import '../chrome/sidebar.dart';
import '../chrome/status_bar.dart';
import '../chrome/tab_state.dart';
import '../chrome/tab_strip.dart';
import '../layout_store.dart';
import '../panes/changes_pane.dart';
import '../panes/output_pane.dart';
import '../panes/plan_pane.dart';
import '../panes/subagents_pane.dart';
import '../panes/usage_pane.dart';
import '../task_registry.dart';
import '../views/file_change_view.dart';
import '../workbench_actions.dart';
import '../workbench_controller.dart';
import '../workspace_change.dart';
import 'task_view.dart';

/// The workbench on a desktop, or a tablet held sideways.
///
/// Agents sit in a strip on the left; the sidebar shows the workspaces and
/// tasks of the agent picked there; the main area holds a tab per task, with
/// the task's output, changes and subagents under it and its plan, usage and
/// subagent details beside it. Every edge between them can be dragged, and
/// where it is left is remembered.
class WideWorkbenchShell extends StatelessWidget {
  const WideWorkbenchShell({
    super.key,
    required this.workbench,
    required this.actions,
    required this.resources,
  });

  final WorkbenchController workbench;
  final WorkbenchActions actions;
  final TranscriptResources resources;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: workbench,
      builder: (context, _) => LayoutBuilder(
        // The scaffold is what gives chips and the composer their material.
        // On a tablet the system draws a status bar above and a home
        // indicator below: the workbench stays clear of both.
        builder: (context, constraints) => Scaffold(
          backgroundColor: panelColor(context),
          body: SafeArea(child: _build(context, constraints)),
        ),
      ),
    );
  }

  Widget _build(BuildContext context, BoxConstraints constraints) {
    final s = AppStrings.current;
    final w = workbench;
    final layout = w.layout;
    final agent = w.sidebarAgent;

    final auxAllowed = useAuxiliaryBar(MediaQuery.sizeOf(context));
    final auxOpen = layout.auxOpen && auxAllowed;

    // What the bars may take at this size, so the conversation keeps its
    // share of the window whatever was remembered from a larger one.
    final room = constraints.maxWidth - ActivityBar.width;
    final sidebarFits =
        room - conversationMinWidth - (auxOpen ? WorkbenchLayout.auxMin : 0) >=
        WorkbenchLayout.sidebarMin;
    final sidebarOpen = layout.sidebarOpen && agent != null && sidebarFits;
    final sidebarMax = math.min(
      WorkbenchLayout.sidebarMax,
      room - conversationMinWidth - (auxOpen ? WorkbenchLayout.auxMin : 0),
    );
    final sidebarWidth = sidebarOpen
        ? math.min(layout.sidebarWidth, sidebarMax)
        : 0.0;
    final auxMax = math.max(
      WorkbenchLayout.auxMin,
      math.min(
        WorkbenchLayout.auxMax,
        room - sidebarWidth - conversationMinWidth,
      ),
    );
    final auxWidth = auxOpen ? math.min(layout.auxWidth, auxMax) : 0.0;

    // The panel under the conversation needs a conversation left above it.
    final bottomRoom =
        constraints.maxHeight -
        WorkbenchTabStrip.height -
        WorkbenchStatusBar.height -
        260;
    final bottomOpen =
        layout.bottomOpen && bottomRoom >= WorkbenchLayout.bottomMin;
    final bottomHeight = layout.bottomHeight
        .clamp(
          WorkbenchLayout.bottomMin,
          math.min(WorkbenchLayout.bottomMax, bottomRoom),
        )
        .toDouble();

    final task = w.activeTask;
    final controller = task?.controller;
    final snapshot = controller?.workspaceSnapshot;
    final sameAgent = controller != null && controller.app.id == agent?.id;
    final diff = w.activeDiff;

    final tabs = <TabItem>[
      for (final tab in w.tabs)
        switch (tab) {
          TaskEntry() => TabItem(
            id: tab.id,
            title: tab.title,
            icon: Icons.chat_bubble_outline_rounded,
            state: tabStateOf(tab.controller),
            detail: '${tab.controller.app.name} · ${tab.title}',
          ),
          DiffTab() => TabItem(
            id: tab.id,
            title: tab.file.path.split('/').last,
            icon: Icons.difference_outlined,
            detail: tab.file.path,
          ),
        },
    ];

    final usage = controller?.usage;

    return ColoredBox(
      color: editorColor(context),
      child: Row(
        children: [
          ActivityBar(
            agents: w.agents,
            selectedId: agent?.id ?? '',
            onSelected: _pickAgent,
            onHome: actions.goHome,
            waiting: {
              for (final app in w.agents)
                if (w.waitingOf(app) > 0) app.id: w.waitingOf(app),
            },
            open: {for (final app in w.agents) app.id: w.tasksOf(app).length},
          ),
          if (sidebarWidth > 0) ...[
            SizedBox(
              width: sidebarWidth,
              child: PanelFrame(
                right: true,
                child: agent == null
                    ? const SizedBox.shrink()
                    : WorkbenchSidebar(
                        agent: agent,
                        openTasks: w.tasksOf(agent),
                        activeTaskId: sameAgent ? task!.id : null,
                        selection: sameAgent ? controller.selection : null,
                        index: w.indexFor(agent),
                        loading: w.indexLoading(agent),
                        onNewTask: () => unawaited(actions.newTask(agent)),
                        onOpenTask: actions.openTask,
                        onSelectWorkspace: (workspace) => unawaited(
                          actions.select(
                            agent,
                            WorkspaceSelection(
                              cwd: workspace.cwd,
                              workspaceName: workspace.name,
                            ),
                          ),
                        ),
                        onSelectTask: (workspace, info) => unawaited(
                          actions.select(
                            agent,
                            WorkspaceSelection(
                              cwd: workspace.cwd,
                              workspaceName: workspace.name,
                              sessionId: info.id,
                              taskTitle: info.title,
                            ),
                          ),
                        ),
                        onPickWorkspace: isBridgeAgent(agent)
                            ? () => unawaited(actions.pickWorkspace(agent))
                            : null,
                      ),
              ),
            ),
            Splitter(
              axis: Axis.vertical,
              onDrag: (delta) => w.setLayout(
                (current) => current.copyWith(
                  sidebarWidth: (current.sidebarWidth + delta)
                      .clamp(WorkbenchLayout.sidebarMin, sidebarMax)
                      .toDouble(),
                ),
              ),
              onReset: () => w.setLayout(
                (current) => current.copyWith(
                  sidebarWidth: WorkbenchLayout.defaultSidebarWidth,
                ),
              ),
            ),
          ],
          Expanded(
            child: Column(
              children: [
                WorkbenchTabStrip(
                  tabs: tabs,
                  activeId: diff?.id ?? task?.id,
                  onSelect: (id) {
                    for (final tab in w.tabs) {
                      if (tab.id == id) w.activateTab(tab);
                    }
                  },
                  onClose: (id) {
                    final entry = w.registry.byId(id);
                    if (entry != null) {
                      unawaited(actions.closeTask(entry));
                    } else {
                      w.closeDiff(id);
                    }
                  },
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _StripButton(
                        icon: Icons.manage_search_rounded,
                        tooltip: s.t('workbench.palette'),
                        onPressed: actions.showPalette,
                      ),
                      const SizedBox(width: 2),
                      _StripButton(
                        icon: Icons.add_rounded,
                        tooltip: s.t('sidebar.newTask'),
                        onPressed: agent == null
                            ? null
                            : () => unawaited(actions.newTask(agent)),
                      ),
                      _StripButton(
                        icon: Icons.view_sidebar_outlined,
                        tooltip: s.t(
                          layout.sidebarOpen
                              ? 'sidebar.collapse'
                              : 'sidebar.expand',
                        ),
                        selected: layout.sidebarOpen,
                        onPressed: () => w.setLayout(
                          (current) => current.copyWith(
                            sidebarOpen: !current.sidebarOpen,
                          ),
                        ),
                      ),
                      _StripButton(
                        icon: Icons.call_to_action_rounded,
                        tooltip: s.t(
                          layout.bottomOpen
                              ? 'workbench.hideBottom'
                              : 'workbench.showBottom',
                        ),
                        selected: layout.bottomOpen,
                        onPressed: () => w.setLayout(
                          (current) =>
                              current.copyWith(bottomOpen: !current.bottomOpen),
                        ),
                      ),
                      if (auxAllowed)
                        _StripButton(
                          icon: Icons.vertical_split_rounded,
                          tooltip: s.t(
                            layout.auxOpen
                                ? 'workbench.hideAux'
                                : 'workbench.showAux',
                          ),
                          selected: layout.auxOpen,
                          onPressed: () => w.setLayout(
                            (current) =>
                                current.copyWith(auxOpen: !current.auxOpen),
                          ),
                        ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(
                              child: _stage(
                                context,
                                auxOpen: auxOpen,
                                bottomOpen: bottomOpen,
                              ),
                            ),
                            if (bottomOpen) ...[
                              Splitter(
                                axis: Axis.horizontal,
                                onDrag: (delta) => w.setLayout(
                                  (current) => current.copyWith(
                                    bottomHeight: (current.bottomHeight + delta)
                                        .clamp(
                                          WorkbenchLayout.bottomMin,
                                          math.min(
                                            WorkbenchLayout.bottomMax,
                                            bottomRoom,
                                          ),
                                        )
                                        .toDouble(),
                                  ),
                                ),
                                onReset: () => w.setLayout(
                                  (current) => current.copyWith(
                                    bottomHeight:
                                        WorkbenchLayout.defaultBottomHeight,
                                  ),
                                ),
                              ),
                              SizedBox(
                                height: bottomHeight,
                                child: PanelFrame(
                                  top: true,
                                  header: _PanelHeader(
                                    tabs: [
                                      PanelTab(
                                        id: 'output',
                                        label: s.t('workbench.output'),
                                        icon: Icons.terminal_rounded,
                                        count:
                                            controller?.operations.length ?? 0,
                                      ),
                                      PanelTab(
                                        id: 'changes',
                                        label: s.t('workspace.changes'),
                                        icon: Icons.difference_outlined,
                                        count: snapshot?.files.length ?? 0,
                                      ),
                                      PanelTab(
                                        id: 'subagents',
                                        label: s.t('subagent.list'),
                                        icon: Icons.groups_outlined,
                                        count:
                                            controller
                                                ?.subagents
                                                .items
                                                .length ??
                                            0,
                                      ),
                                    ],
                                    selectedId: layout.bottomPane,
                                    onSelected: (id) => w.setLayout(
                                      (current) =>
                                          current.copyWith(bottomPane: id),
                                    ),
                                    onClose: () => w.setLayout(
                                      (current) =>
                                          current.copyWith(bottomOpen: false),
                                    ),
                                  ),
                                  child: switch (layout.bottomPane) {
                                    'changes' => ChangesPane(
                                      files:
                                          snapshot?.files ??
                                          const <WorkspaceFileChange>[],
                                      onOpenFile: task == null
                                          ? null
                                          : (file) => w.openDiff(task, file),
                                    ),
                                    'subagents' => SubagentsPane(
                                      subagents:
                                          controller?.subagents.items ??
                                          const [],
                                      focusedId: controller?.focusedSubagentId,
                                      focusRevision:
                                          controller?.focusRevision ?? 0,
                                    ),
                                    _ => OutputPane(
                                      operations:
                                          controller?.operations ?? const [],
                                    ),
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (auxWidth > 0) ...[
                        Splitter(
                          axis: Axis.vertical,
                          onDrag: (delta) => w.setLayout(
                            (current) => current.copyWith(
                              auxWidth: (current.auxWidth + delta)
                                  .clamp(WorkbenchLayout.auxMin, auxMax)
                                  .toDouble(),
                            ),
                          ),
                          onReset: () => w.setLayout(
                            (current) => current.copyWith(
                              auxWidth: WorkbenchLayout.defaultAuxWidth,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: auxWidth,
                          child: PanelFrame(
                            left: true,
                            header: _PanelHeader(
                              tabs: [
                                PanelTab(
                                  id: 'plan',
                                  label: s.t('workspace.plan'),
                                  icon: Icons.route_outlined,
                                  count: snapshot?.plan.length ?? 0,
                                ),
                                PanelTab(
                                  id: 'usage',
                                  label: s.t('usage.title'),
                                  icon: Icons.data_usage_rounded,
                                  count: 0,
                                ),
                                PanelTab(
                                  id: 'subagents',
                                  label: s.t('subagent.list'),
                                  icon: Icons.groups_outlined,
                                  count:
                                      controller?.subagents.items.length ?? 0,
                                ),
                              ],
                              selectedId: layout.auxPane,
                              onSelected: (id) => w.setLayout(
                                (current) => current.copyWith(auxPane: id),
                              ),
                              onClose: () => w.setLayout(
                                (current) => current.copyWith(auxOpen: false),
                              ),
                            ),
                            child: switch (layout.auxPane) {
                              'usage' =>
                                controller == null
                                    ? const SizedBox.shrink()
                                    : UsagePane(controller: controller),
                              'subagents' => SubagentsPane(
                                subagents:
                                    controller?.subagents.items ?? const [],
                                focusedId: controller?.focusedSubagentId,
                                focusRevision: controller?.focusRevision ?? 0,
                              ),
                              _ => PlanPane(plan: snapshot?.plan ?? const []),
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (controller != null)
                  WorkbenchStatusBar(
                    state: tabStateOf(controller),
                    agentName: controller.app.name,
                    workspace: taskLocation(controller),
                    contextLeft: usage == null || usage.size <= 0
                        ? null
                        : (usage.size - usage.used).clamp(0, usage.size),
                    waiting: w.waiting,
                    onUsage: actions.showUsage,
                    onWaiting: actions.showWaiting,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// What is in front in the main area: a change in its tab, the task's
  /// conversation, or a way to start one.
  Widget _stage(
    BuildContext context, {
    required bool auxOpen,
    required bool bottomOpen,
  }) {
    final w = workbench;
    final diff = w.activeDiff;
    if (diff != null) {
      return ColoredBox(
        color: editorColor(context),
        child: FileDiffView(file: w.fileOf(diff)),
      );
    }
    final task = w.activeTask;
    final agent = w.sidebarAgent;
    if (task == null) {
      return WorkbenchEmpty(
        agents: w.agents,
        onNewTask: agent == null
            ? () {}
            : () => unawaited(actions.newTask(agent)),
        onAgent: (app) => unawaited(actions.newTask(app)),
      );
    }
    // The plan and the subagents float over the transcript only where no
    // panel shows them.
    return ColoredBox(
      color: editorColor(context),
      child: conversationFor(
        task,
        resources: resources,
        actions: actions,
        wide: true,
        onOpenDiff: (path) => _openChanged(task, path),
        overlays: (
          plan: !auxOpen || w.layout.auxPane != 'plan',
          subagents: !auxOpen && !bottomOpen,
        ),
      ),
    );
  }

  /// Shows how [task] changed the file at [path] in a tab, as the task last
  /// changed it.
  void _openChanged(TaskEntry task, String path) {
    for (final file in task.controller.workspaceSnapshot.files) {
      if (file.path == path) {
        workbench.openDiff(task, file);
        return;
      }
    }
  }

  /// Picking an agent brings its task in front, the one used last; an agent
  /// without one starts its first.
  void _pickAgent(MiniApp app) {
    final open = workbench.tasksOf(app);
    workbench.showInSidebar(app);
    if (open.isEmpty) {
      unawaited(actions.newTask(app));
      return;
    }
    var latest = open.first;
    for (final entry in open.skip(1)) {
      if (entry.lastUsed.isAfter(latest.lastUsed)) latest = entry;
    }
    workbench.activateTask(latest);
  }
}

bool isBridgeAgent(MiniApp app) =>
    BridgeAgent.forTransport(app.acp?.transport) != null;

/// The tabs along the top of a docked panel, and a way to close it.
class _PanelHeader extends StatelessWidget {
  const _PanelHeader({
    required this.tabs,
    required this.selectedId,
    required this.onSelected,
    required this.onClose,
  });

  final List<PanelTab> tabs;
  final String selectedId;
  final ValueChanged<String> onSelected;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: PanelTabs(
            tabs: tabs,
            selectedId: selectedId,
            onSelected: onSelected,
            height: 32,
          ),
        ),
        _StripButton(
          icon: Icons.close_rounded,
          tooltip: AppStrings.current.t('workbench.closePanel'),
          onPressed: onClose,
        ),
      ],
    );
  }
}

/// A button of the workbench's strips: compact, with room for a pointer.
class _StripButton extends StatelessWidget {
  const _StripButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  /// Drawn as on while what it shows is shown.
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      color: selected ? theme.colorScheme.primary : null,
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      splashRadius: 16,
    );
  }
}
