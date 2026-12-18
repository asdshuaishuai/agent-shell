import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../../models/workspace_selection.dart';
import '../../services/bridge_agents.dart';
import '../../ui/adaptive_layout.dart';
import '../../ui/app_widgets.dart';
import '../agent_avatar.dart';
import '../chrome/activity_bar.dart';
import '../chrome/all_agents_sidebar.dart';
import '../chrome/commands.dart' show tabTitle, altKeyName;
import '../chrome/sidebar.dart';
import '../chrome/status_bar.dart';
import '../chrome/tab_state.dart';
import '../chrome/tab_strip.dart';
import '../layout_store.dart';
import '../panes/changes_pane.dart';
import '../panes/files_pane.dart';
import '../panes/output_pane.dart';
import '../panes/plan_pane.dart';
import '../panes/settings_pane.dart';
import '../panes/subagents_pane.dart';
import '../panes/usage_pane.dart';
import '../task_controller.dart';
import '../task_registry.dart';
import '../views/file_change_view.dart';
import '../views/file_view.dart';
import '../views/task_settings_view.dart' show hasSettings, modelLabel;
import '../workbench_actions.dart';
import '../workbench_controller.dart';
import '../workspace_change.dart';
import 'task_view.dart';

/// The workbench on a desktop, or a tablet held sideways.
///
/// Agents sit in a strip on the left, under the way to the files of the
/// workspace at hand; the sidebar shows the workspaces and tasks of the agent
/// picked there, or those files as a tree; the main area holds a tab per task,
/// a task's change or file, with
/// the task's output, changes and subagents under it and its plan, usage,
/// subagent details and settings beside it. In a wide window a second tab is shown beside
/// the one in front. Every edge between them can be dragged, and where it is
/// left is remembered.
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
    final size = MediaQuery.sizeOf(context);

    final split = w.splitShown(size);
    final beside = split ? w.splitTab : null;

    // What the user is at: the pane in front, or the one beside once they
    // went into it. The panels, the status line and the keys are about it.
    final current = w.currentTab(size);
    final task = w.currentTask(size);
    final controller = task?.controller;
    final sameAgent = controller != null && controller.app.id == agent?.id;

    // Beside two conversations the plan bar gives way in a narrower window.
    final auxAllowed = useAuxiliaryBar(size, split: split);
    final auxOpen = layout.auxOpen && auxAllowed;
    final filesInSidebar = layout.sidebarView == 'files';

    // What the bars may take at this size, so the conversation keeps its
    // share of the window whatever was remembered from a larger one. The
    // main area keeps room for a conversation, or for two with the edge
    // between them; every bar shown takes its own edge with it.
    final edge = Splitter.thicknessOf(context);
    final room = constraints.maxWidth - ActivityBar.width;
    final stageMin = split
        ? 2 * conversationMinWidth + edge
        : conversationMinWidth;
    final forAux = auxOpen ? edge + WorkbenchLayout.auxMin : 0.0;
    final sidebarFits =
        room - edge - WorkbenchLayout.sidebarMin - forAux >= stageMin;
    final sidebarOpen =
        layout.sidebarOpen &&
        sidebarFits &&
        (filesInSidebar || agent != null || w.showsAllAgents);
    final sidebarMax = math.min(
      WorkbenchLayout.sidebarMax,
      room - edge - forAux - stageMin,
    );
    final sidebarWidth = sidebarOpen
        ? math.min(layout.sidebarWidth, sidebarMax)
        : 0.0;
    final auxMax = math.max(
      WorkbenchLayout.auxMin,
      math.min(
        WorkbenchLayout.auxMax,
        room - (sidebarOpen ? edge + sidebarWidth : 0) - edge - stageMin,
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

    // Where two fit and there is a second tab to show, a tab says how it
    // can be shown beside the one in front; the one beside already does.
    final canBeside = useSideBySide(size) && w.splitCandidate != null;
    String? hint(String id) => canBeside && id != beside?.id
        ? s.t('workbench.splitHint', args: {'modifier': altKeyName})
        : null;

    final tabs = <TabItem>[
      for (final tab in w.tabs)
        switch (tab) {
          TaskEntry() => TabItem(
            id: tab.id,
            title: tab.title,
            leading: AgentAvatar(agent: tab.controller.app, size: 18),
            icon: Icons.chat_bubble_outline_rounded,
            state: tabStateOf(tab.controller),
            detail: '${tab.controller.app.name} · ${tab.title}',
            hint: hint(tab.id),
          ),
          DiffTab() => TabItem(
            id: tab.id,
            title: tabTitle(tab),
            icon: Icons.difference_outlined,
            detail: tab.path,
            hint: hint(tab.id),
          ),
          FileTab() => TabItem(
            id: tab.id,
            title: tabTitle(tab),
            icon: fileIconOf(tab.path),
            detail: tab.path,
            hint: hint(tab.id),
          ),
        },
    ];

    // The other pane on screen, when there are two.
    final other = {w.activeTab?.id, beside?.id}..remove(current?.id);
    final shownBeside = other.firstOrNull;

    return ColoredBox(
      color: editorColor(context),
      child: Row(
        children: [
          ActivityBar(
            agents: w.agents,
            selectedId: agent?.id ?? '',
            onSelected: _pickAgent,
            onHome: actions.goHome,
            allSelected: w.showsAllAgents,
            onShowAll: w.showAllInSidebar,
            totalOpen: w.registry.tasks.length,
            totalWaiting: w.waiting,
            filesSelected: filesInSidebar,
            onFiles: w.showFilesInSidebar,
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
                child: filesInSidebar
                    ? _filesSidebar(context, task, size)
                    : agent == null
                    ? AllAgentsSidebar(
                        agents: w.agents,
                        tasks: w.registry.tasks,
                        activeTaskId: task?.id,
                        onOpenTask: actions.openTask,
                        onSelectAgent: _pickAgent,
                        onNewTask: () {
                          final target = w.newTaskAgent;
                          if (target != null) {
                            unawaited(actions.newTask(target));
                          }
                        },
                      )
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
                  activeId: current?.id,
                  besideId: shownBeside,
                  onSelect: (id) {
                    for (final tab in w.tabs) {
                      if (tab.id == id) w.activateTab(tab);
                    }
                  },
                  onSelectBeside: useSideBySide(size)
                      ? (id) {
                          // The one beside already: asking for it lets it go.
                          if (split && beside?.id == id) {
                            w.closeSplit();
                            return;
                          }
                          for (final tab in w.tabs) {
                            if (tab.id == id) w.showBeside(tab);
                          }
                        }
                      : null,
                  onClose: (id) {
                    final entry = w.registry.byId(id);
                    if (entry != null) {
                      unawaited(actions.closeTask(entry));
                    } else {
                      w.closeTab(id);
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
                        onPressed: w.newTaskAgent == null
                            ? null
                            : () => unawaited(actions.newTask(w.newTaskAgent!)),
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
                      // Two side by side only fit in a wide window, and only
                      // once there is a second tab to show.
                      if (useSideBySide(size))
                        _StripButton(
                          icon: Icons.view_column_outlined,
                          tooltip: s.t(
                            split
                                ? 'workbench.splitHide'
                                : 'workbench.splitShow',
                          ),
                          selected: split,
                          onPressed: split || w.splitCandidate != null
                              ? () => w.toggleSplit(size)
                              : null,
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
                                split: split,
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
                                child: _bottomPanel(context, task, layout),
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
                          child: _auxiliaryPanel(context, task, layout),
                        ),
                      ],
                    ],
                  ),
                ),
                if (controller != null) _statusBar(context, task!, controller),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusBar(
    BuildContext context,
    TaskEntry task,
    TaskController controller,
  ) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final usage = controller.usage;
      return WorkbenchStatusBar(
        state: tabStateOf(controller),
        agentName: controller.app.name,
        workspace: taskLocation(controller),
        model: modelLabel(controller.settings),
        contextLeft: usage == null || usage.size <= 0
            ? null
            : (usage.size - usage.used).clamp(0, usage.size),
        waiting: workbench.waiting,
        onUsage: actions.showUsage,
        onModel: hasSettings(controller.settings)
            ? () => actions.showSettings(task)
            : null,
        onWaiting: actions.showWaiting,
      );
    },
  );

  Widget _bottomPanel(
    BuildContext context,
    TaskEntry? task,
    WorkbenchLayout layout,
  ) {
    final controller = task?.controller;
    if (controller == null) {
      return PanelFrame(
        top: true,
        header: _PanelHeader(
          tabs: [
            PanelTab(
              id: 'output',
              label: AppStrings.current.t('workbench.output'),
              icon: Icons.terminal_rounded,
            ),
            PanelTab(
              id: 'changes',
              label: AppStrings.current.t('workspace.changes'),
              icon: Icons.difference_outlined,
            ),
            PanelTab(
              id: 'subagents',
              label: AppStrings.current.t('subagent.list'),
              icon: Icons.groups_outlined,
            ),
          ],
          selectedId: layout.bottomPane,
          onSelected: (id) => workbench.setLayout(
            (current) => current.copyWith(bottomPane: id),
          ),
          onClose: () => workbench.setLayout(
            (current) => current.copyWith(bottomOpen: false),
          ),
        ),
        child: const SizedBox.shrink(),
      );
    }
    final TaskEntry currentTask = task!;
    return ListenableBuilder(
      listenable: controller.workspaceChanges,
      builder: (context, _) {
        final snapshot = controller.workspaceSnapshot;
        return PanelFrame(
          top: true,
          header: _PanelHeader(
            tabs: [
              PanelTab(
                id: 'output',
                label: AppStrings.current.t('workbench.output'),
                icon: Icons.terminal_rounded,
                count: controller.operations.length,
              ),
              PanelTab(
                id: 'changes',
                label: AppStrings.current.t('workspace.changes'),
                icon: Icons.difference_outlined,
                count: snapshot.files.length,
              ),
              PanelTab(
                id: 'subagents',
                label: AppStrings.current.t('subagent.list'),
                icon: Icons.groups_outlined,
                count: controller.subagents.items.length,
              ),
            ],
            selectedId: layout.bottomPane,
            onSelected: (id) => workbench.setLayout(
              (current) => current.copyWith(bottomPane: id),
            ),
            onClose: () => workbench.setLayout(
              (current) => current.copyWith(bottomOpen: false),
            ),
          ),
          child: switch (layout.bottomPane) {
            'changes' => ChangesPane(
              files: snapshot.files,
              onOpenFile: (file) => workbench.openDiff(currentTask, file),
            ),
            'subagents' => SubagentsPane(
              subagents: controller.subagents.items,
              focusedId: controller.focusedSubagentId,
              focusRevision: controller.focusRevision,
            ),
            _ => OutputPane(operations: controller.operations),
          },
        );
      },
    );
  }

  Widget _auxiliaryPanel(
    BuildContext context,
    TaskEntry? task,
    WorkbenchLayout layout,
  ) {
    final controller = task?.controller;
    if (controller == null) {
      return PanelFrame(
        left: true,
        header: _PanelHeader(
          tabs: [
            PanelTab(
              id: 'plan',
              label: AppStrings.current.t('workspace.plan'),
              icon: Icons.route_outlined,
            ),
            PanelTab(
              id: 'usage',
              label: AppStrings.current.t('usage.title'),
              icon: Icons.data_usage_rounded,
            ),
            PanelTab(
              id: 'subagents',
              label: AppStrings.current.t('subagent.list'),
              icon: Icons.groups_outlined,
            ),
          ],
          selectedId: layout.auxPane,
          onSelected: (id) =>
              workbench.setLayout((current) => current.copyWith(auxPane: id)),
          onClose: () => workbench.setLayout(
            (current) => current.copyWith(auxOpen: false),
          ),
          settingsShown: layout.auxPane == 'model',
          onSettings: () => workbench.setLayout(
            (current) => current.copyWith(auxOpen: true, auxPane: 'model'),
          ),
        ),
        child: const SizedBox.shrink(),
      );
    }
    final listenable = layout.auxPane == 'usage' || layout.auxPane == 'model'
        ? controller
        : controller.workspaceChanges;
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final snapshot = controller.workspaceSnapshot;
        return PanelFrame(
          left: true,
          header: _PanelHeader(
            tabs: [
              PanelTab(
                id: 'plan',
                label: AppStrings.current.t('workspace.plan'),
                icon: Icons.route_outlined,
                count: snapshot.plan.length,
              ),
              PanelTab(
                id: 'usage',
                label: AppStrings.current.t('usage.title'),
                icon: Icons.data_usage_rounded,
              ),
              PanelTab(
                id: 'subagents',
                label: AppStrings.current.t('subagent.list'),
                icon: Icons.groups_outlined,
                count: controller.subagents.items.length,
              ),
            ],
            selectedId: layout.auxPane,
            onSelected: (id) =>
                workbench.setLayout((current) => current.copyWith(auxPane: id)),
            onClose: () => workbench.setLayout(
              (current) => current.copyWith(auxOpen: false),
            ),
            settingsShown: layout.auxPane == 'model',
            onSettings: () => workbench.setLayout(
              (current) => current.copyWith(auxOpen: true, auxPane: 'model'),
            ),
          ),
          child: switch (layout.auxPane) {
            'model' => SettingsPane(controller: controller),
            'usage' => UsagePane(controller: controller),
            'subagents' => SubagentsPane(
              subagents: controller.subagents.items,
              focusedId: controller.focusedSubagentId,
              focusRevision: controller.focusRevision,
            ),
            _ => PlanPane(plan: snapshot.plan, plans: controller.planItems),
          },
        );
      },
    );
  }

  /// What the main area shows: the tab in front and, where two fit and one
  /// was asked for, another beside it. The edge between them can be dragged.
  Widget _stage(
    BuildContext context, {
    required bool auxOpen,
    required bool bottomOpen,
    required bool split,
  }) {
    final w = workbench;
    final size = MediaQuery.sizeOf(context);
    final beside = split ? w.splitTab : null;
    final besideIsCurrent =
        beside != null && w.currentTab(size)?.id == beside.id;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Each pane keeps a conversation's width, wherever the edge is left.
        final room = math.max(
          1.0,
          constraints.maxWidth - Splitter.thicknessOf(context),
        );
        final least = math.min(conversationMinWidth / room, 0.5);
        double kept(double fraction) => fraction
            .clamp(math.max(0.2, least), math.min(0.8, 1 - least))
            .toDouble();
        final front = room * kept(w.layout.splitFraction);
        return Row(
          children: [
            Expanded(
              child: Listener(
                // Going into the pane in front makes its task the one the
                // workbench talks about again.
                onPointerDown: (_) => w.useSplit(false),
                child: _inFront(
                  context,
                  current: !besideIsCurrent,
                  auxOpen: auxOpen,
                  bottomOpen: bottomOpen,
                ),
              ),
            ),
            if (beside != null) ...[
              Splitter(
                axis: Axis.vertical,
                // From where the edge is, which may not be where it was
                // remembered: a pane never gives up its width.
                onDrag: (delta) => w.setLayout(
                  (current) => current.copyWith(
                    splitFraction: kept(
                      kept(current.splitFraction) + delta / room,
                    ),
                  ),
                ),
                onReset: () => w.setLayout(
                  (current) => current.copyWith(
                    splitFraction: WorkbenchLayout.defaultSplitFraction,
                  ),
                ),
              ),
              SizedBox(
                width: room - front,
                child: _beside(
                  context,
                  beside,
                  current: besideIsCurrent,
                  auxOpen: auxOpen,
                  bottomOpen: bottomOpen,
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  /// The tab in front: a change, the task's conversation, or a way to start
  /// one.
  Widget _inFront(
    BuildContext context, {
    required bool current,
    required bool auxOpen,
    required bool bottomOpen,
  }) {
    final w = workbench;
    return switch (w.activeTab) {
      DiffTab change => _diff(context, change),
      FileTab file => _file(file),
      TaskEntry task => _conversation(
        context,
        task,
        current: current,
        auxOpen: auxOpen,
        bottomOpen: bottomOpen,
      ),
      null => WorkbenchEmpty(
        agents: w.agents,
        onNewTask: w.newTaskAgent == null
            ? () {}
            : () => unawaited(actions.newTask(w.newTaskAgent!)),
        onAgent: (app) => unawaited(actions.newTask(app)),
      ),
    };
  }

  /// The pane beside the one in front: a tab of its own under a strip that
  /// says which.
  Widget _beside(
    BuildContext context,
    WorkbenchTab tab, {
    required bool current,
    required bool auxOpen,
    required bool bottomOpen,
  }) {
    final w = workbench;
    final task = w.taskOf(tab);
    return _SplitPane(
      title: tabTitle(tab),
      detail: switch (tab) {
        TaskEntry() => '${tab.controller.app.name} · ${tab.title}',
        DiffTab() => tab.path,
        FileTab() => tab.path,
      },
      leading: switch (tab) {
        TaskEntry() => AgentAvatar(agent: tab.controller.app, size: 16),
        DiffTab() => const Icon(Icons.difference_outlined, size: 15),
        FileTab() => Icon(fileIconOf(tab.path), size: 15),
      },
      state: task == null ? TabState.idle : tabStateOf(task.controller),
      onUse: () => w.useSplit(true),
      onSwap: w.swapSplit,
      onClose: w.closeSplit,
      child: switch (tab) {
        DiffTab() => _diff(context, tab),
        FileTab() => _file(tab),
        TaskEntry() => _conversation(
          context,
          tab,
          current: current,
          auxOpen: auxOpen,
          bottomOpen: bottomOpen,
          beside: true,
        ),
      },
    );
  }

  Widget _diff(BuildContext context, DiffTab tab) {
    final task = workbench.registry.byId(tab.taskId);
    if (task == null) {
      return ColoredBox(
        color: editorColor(context),
        child: FileDiffView(file: tab.file),
      );
    }
    return ListenableBuilder(
      listenable: task.controller.workspaceChanges,
      builder: (context, _) => ColoredBox(
        color: editorColor(context),
        child: FileDiffView(file: workbench.fileOf(tab)),
      ),
    );
  }

  /// The file [tab] shows as it is on disk. When the task changed it, the
  /// change is a step away.
  Widget _file(FileTab tab) {
    final w = workbench;
    final task = w.registry.byId(tab.taskId);
    if (task == null) {
      return FileView(folder: null, path: tab.path, files: w.files);
    }
    return ListenableBuilder(
      listenable: task.controller.workspaceChanges,
      builder: (context, _) {
        WorkspaceFileChange? latest;
        for (final file in task.controller.workspaceSnapshot.files) {
          if (file.path == tab.path) latest = file;
        }
        final change = latest;
        return FileView(
          folder: w.folderOf(task),
          path: tab.path,
          files: w.files,
          change: change,
          onOpenChange: change == null ? null : () => w.openDiff(task, change),
        );
      },
    );
  }

  /// The files of the workspace at hand, as a tree under the workspace's
  /// name. A file is shown in the pane the user is at, or beside what is in
  /// front when it is asked for that way.
  Widget _filesSidebar(BuildContext context, TaskEntry? task, Size size) {
    final w = workbench;
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final folder = task == null ? null : w.folderOf(task);
    final besideShown = w.splitShown(size);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
          child: Row(
            children: [
              Expanded(
                child: Tooltip(
                  message: folder?.cwd ?? '',
                  waitDuration: const Duration(milliseconds: 600),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.t('workbench.files'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      Text(
                        folder?.cwd.split('/').last ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: s.t('workbench.filesRefresh'),
                onPressed: folder == null
                    ? null
                    : () => unawaited(w.files.refresh(folder)),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
        ),
        Expanded(
          child: task == null
              ? FilesPane(
                  files: w.files,
                  folder: null,
                  changed: const {},
                  canBeside: useSideBySide(size),
                  onOpenFile: (path, {beside = false}) {},
                )
              : ListenableBuilder(
                  listenable: task.controller.workspaceChanges,
                  builder: (context, _) {
                    final changed = task.controller.workspaceSnapshot.files;
                    return FilesPane(
                      files: w.files,
                      folder: folder,
                      changed: {for (final file in changed) file.path: file},
                      onOpenChange: (path) => w.openDiff(
                        task,
                        changed.firstWhere((file) => file.path == path),
                      ),
                      activePath: switch (w.activeTab) {
                        final FileTab file => file.path,
                        _ => null,
                      },
                      canBeside: useSideBySide(size),
                      onOpenFile: (path, {beside = false}) {
                        final inBeside =
                            besideShown &&
                            w.currentTab(size)?.id == w.splitTab?.id;
                        w.openFile(task, path, beside: beside || inBeside);
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// The conversation of [task], wherever it stands. The plan and the
  /// subagents float over the transcript only where no panel shows them, and
  /// the panels show the task the user is at.
  Widget _conversation(
    BuildContext context,
    TaskEntry task, {
    required bool current,
    required bool auxOpen,
    required bool bottomOpen,
    bool beside = false,
  }) {
    return ColoredBox(
      color: editorColor(context),
      child: conversationFor(
        task,
        resources: resources,
        actions: actions,
        wide: true,
        // A change opened from beside stays beside: it shows where it was
        // asked for.
        onOpenDiff: beside
            ? (path) => _openChanged(task, path, beside: true)
            : (path) => _openChanged(task, path),
        overlays: (
          plan: !current || !auxOpen || workbench.layout.auxPane != 'plan',
          subagents: !current || (!auxOpen && !bottomOpen),
        ),
      ),
    );
  }

  /// Shows how [task] changed the file at [path] in a tab, as the task last
  /// changed it.
  void _openChanged(TaskEntry task, String path, {bool beside = false}) {
    for (final file in task.controller.workspaceSnapshot.files) {
      if (file.path == path) {
        workbench.openDiff(task, file, beside: beside);
        return;
      }
    }
  }

  /// Picking an agent brings its task in front, the one used last; an agent
  /// without one starts its first.
  void _pickAgent(MiniApp app) {
    final open = workbench.tasksOf(app);
    workbench.showTasksInSidebar(app);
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
    this.onSettings,
    this.settingsShown = false,
  });

  final List<PanelTab> tabs;
  final String selectedId;
  final ValueChanged<String> onSelected;
  final VoidCallback onClose;

  /// Shows the model and settings of the task in the panel. Null for a panel
  /// that has none to show, as the one under the conversation.
  final VoidCallback? onSettings;

  /// Drawn as on while the settings are what the panel shows.
  final bool settingsShown;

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
        if (onSettings case final onSettings?)
          _StripButton(
            icon: Icons.tune_rounded,
            tooltip: AppStrings.current.t('workbench.settingsTitle'),
            selected: settingsShown,
            onPressed: onSettings,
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

/// The pane beside the one in front: a tab under a strip that says which it
/// is, with a way to swap the two panes and to let go of this one.
///
/// Going into the pane, by pointer or by keyboard, makes its task the one the
/// workbench talks about.
class _SplitPane extends StatelessWidget {
  const _SplitPane({
    required this.leading,
    required this.title,
    required this.detail,
    required this.state,
    required this.onUse,
    required this.onSwap,
    required this.onClose,
    required this.child,
  });

  /// As high as the header of a docked panel, which it sits level with.
  static const headerHeight = 32.0;

  final Widget leading;
  final String title;

  /// The whole of what the title shortens, for the tooltip.
  final String detail;
  final TabState state;
  final VoidCallback onUse;
  final VoidCallback onSwap;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return ColoredBox(
      color: editorColor(context),
      child: Column(
        children: [
          // The strip is not the pane. Swapping the two or letting this one
          // go is not going into it.
          Container(
            height: headerHeight,
            padding: const EdgeInsets.fromLTRB(10, 0, 2, 0),
            decoration: BoxDecoration(
              color: panelColor(context),
              border: Border(bottom: BorderSide(color: hairlineColor(context))),
            ),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 7),
                Expanded(
                  child: Tooltip(
                    message: detail,
                    waitDuration: const Duration(milliseconds: 600),
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                tabMark(state, theme.colorScheme.error),
                _StripButton(
                  icon: Icons.swap_horiz_rounded,
                  tooltip: s.t('workbench.splitSwap'),
                  onPressed: onSwap,
                ),
                _StripButton(
                  icon: Icons.close_rounded,
                  tooltip: s.t('workbench.splitHide'),
                  onPressed: onClose,
                ),
              ],
            ),
          ),
          Expanded(
            child: Listener(
              // Going into the pane: the workbench talks about its task.
              onPointerDown: (_) => onUse(),
              child: Focus(
                // So does arriving in it by keyboard.
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (focused) {
                  if (focused) onUse();
                },
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
