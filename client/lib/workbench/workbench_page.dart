import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/github.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../models/subagent.dart';
import '../models/workspace_selection.dart';
import '../pages/add_dialogs.dart' show showBridgeTokenDialog;
import '../pages/workspace_picker_sheet.dart' show showWorkspacePicker;
import '../services/agent_settings_store.dart';
import '../services/agent_workspaces.dart';
import '../services/bridge_agents.dart';
import '../services/bridge_credentials.dart';
import '../services/transport_security.dart';
import 'task_controller.dart';
import '../ui/adaptive_layout.dart';
import '../ui/app_background.dart';
import '../ui/haptics.dart';
import 'chrome/command_palette.dart';
import 'chrome/commands.dart';
import 'chrome/menu_bar.dart';
import '../widgets/subagent_detail.dart';
import '../widgets/usage_sheet.dart';
import 'layout_store.dart';
import 'recent_tasks.dart';
import 'shell/compact_workbench_shell.dart';
import 'shell/task_view.dart';
import 'shell/wide_workbench_shell.dart';
import 'task_registry.dart';
import 'views/code_highlighter.dart';
import 'views/task_settings_view.dart' show showTaskSettingsSheet;
import 'workbench_actions.dart';
import 'workbench_controller.dart';

/// Every task the user has with every agent, in one place.
///
/// The page owns what needs the user's answer (which workspace a task starts
/// in, whether a running task may be stopped) and leaves the rest to the shell
/// that fits the window.
class WorkbenchPage extends StatefulWidget {
  const WorkbenchPage({
    super.key,
    required this.app,
    this.agents = const [],
    this.initialPrompt,
    this.initialSelection,
    this.recentStore,
    this.settingsStore,
  });

  final MiniApp app;

  /// Other agents a task can be started of, as the activity bar lists them.
  final List<MiniApp> agents;

  /// Sent to [app] as soon as its first task has a session.
  final String? initialPrompt;

  /// Where [app]'s first task starts: a workspace for a new task, or one with
  /// the agent's id of a task to pick up again. Null when the user is asked.
  final WorkspaceSelection? initialSelection;

  /// Where the tasks in front are put down as recent. The start page, which
  /// lists them, gives the one it reads; without one the page keeps its own.
  final RecentTasksStore? recentStore;

  /// What the user chose for each agent before, so a new task starts with
  /// the model and settings of the agent's last one. The start page gives the
  /// one it reads; without one the tasks only remember for this run.
  final AgentSettingsStore? settingsStore;

  /// Replaces the real agents while the page is under test, or shows the
  /// fixed data of the demo. Null in normal use.
  static AgentSessionFactory? debugSessionFactory;

  /// Stands in for the saved arrangement while the page is under test, or
  /// shows fixed data. The page disposes it, so a test gives a new one each
  /// time.
  static LayoutStore? debugLayoutStore;

  /// Opens the workbench's tasks in place of the agent's first one, while
  /// the page shows fixed data.
  static Future<void> Function(WorkbenchController workbench)? debugSeed;

  @override
  State<WorkbenchPage> createState() => _WorkbenchPageState();
}

class _WorkbenchPageState extends State<WorkbenchPage> {
  WorkbenchController? _workbench;
  late final WorkbenchActions _actions;
  late final TranscriptResources _resources;
  final _highlighter = CodeHighlighter(githubTheme);

  /// Where the focus rests when nothing in the workbench holds it, so that the
  /// keys keep being heard.
  final _keys = FocusScopeNode(debugLabel: 'workbench');

  /// What the user typed to each task and has not sent yet.
  final _drafts = <String, TextEditingController>{};

  /// Where each task's transcript was left, for when it is shown again.
  final _places = <String, TranscriptPlace>{};

  /// What is to be sent as soon as its task has a session.
  final _pendingPrompts = <String, String>{};
  bool _picking = false;

  /// Set once the agent's first task has been opened, or the user was asked
  /// and backed out: until then the workbench would say it holds nothing.
  bool _ready = false;

  /// Set once leaving was agreed, so the way back is not asked for twice.
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _actions = WorkbenchActions(
      newTask: _newTask,
      pickWorkspace: _pickWorkspace,
      select: _select,
      openTask: _openEntry,
      closeTask: _closeTask,
      retry: _retry,
      updateToken: _updateToken,
      showSubagent: _showSubagent,
      showAllSubagents: _showAllSubagents,
      showUsage: _showUsage,
      showSettings: _showSettings,
      showPalette: _showPalette,
      showWaiting: _showWaiting,
      goHome: () => unawaited(_leave(home: true)),
    );
    _resources = TranscriptResources(
      highlighter: _highlighter,
      draftFor: _draftFor,
      placeFor: _placeFor,
    );
    FocusManager.instance.addListener(_keepTheKeys);
    unawaited(_start());
  }

  @override
  void dispose() {
    final workbench = _workbench;
    if (workbench != null) {
      workbench.removeListener(_onWorkbenchChanged);
      // The tasks end first, so nothing is left to be told of a change.
      unawaited(workbench.close().whenComplete(workbench.dispose));
    }
    FocusManager.instance.removeListener(_keepTheKeys);
    _keys.dispose();
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    super.dispose();
  }

  /// Brings the focus back once it has been let go past the workbench.
  ///
  /// A key is heard only from inside the workbench. What lets go of the focus
  /// hands it to the scope around itself, and a scope that lets go hands it
  /// to the scope around *it*: out past the workbench, where no key is heard
  /// and nothing shows it. So whenever the focus sits on one of the scopes
  /// around the workbench, the workbench takes it back. A dialog or a menu
  /// holds the focus in a tree of its own, beside the workbench, and is left
  /// alone.
  void _keepTheKeys() {
    if (!mounted) return;
    for (FocusNode? node = _keys.parent; node != null; node = node.parent) {
      if (node.hasPrimaryFocus) {
        _keys.requestFocus();
        return;
      }
    }
  }

  /// Reads the arrangement the user left, then opens the agent's task.
  Future<void> _start() async {
    final store = WorkbenchPage.debugLayoutStore ?? await LayoutStore.load();
    if (!mounted) {
      store.dispose();
      return;
    }
    final app = widget.app;
    final workbench = WorkbenchController(
      agents: [
        app,
        for (final other in widget.agents)
          if (other.id != app.id) other,
      ],
      layoutStore: store,
      recentStore: widget.recentStore,
      registry: TaskRegistry(
        sessionFactory: WorkbenchPage.debugSessionFactory,
        settingsStore: widget.settingsStore,
      ),
    );
    _workbench = workbench;
    workbench.addListener(_onWorkbenchChanged);
    if (workbench.agents.length > 1) workbench.showAllInSidebar();
    try {
      final seed = WorkbenchPage.debugSeed;
      if (seed != null) {
        await seed(workbench);
      } else {
        await _openFromStart(workbench, app);
      }
    } finally {
      // The user may have been asked and backed out of a workbench that
      // cannot be left: then it starts empty.
      if (mounted) setState(() => _ready = true);
    }
  }

  void _onWorkbenchChanged() {
    if (!mounted) return;
    setState(() {});
    _sendPendingPrompts();
  }

  /// Sends what was asked of the task in front before it had a session.
  void _sendPendingPrompts() {
    final workbench = _workbench;
    if (workbench == null) return;
    final entry = workbench.activeTask;
    if (entry == null) return;
    final prompt = _pendingPrompts[entry.id];
    if (prompt == null || entry.controller.session == null) return;
    _pendingPrompts.remove(entry.id);
    // Nothing is put in the composer: the message shows in the transcript
    // like one that was typed and sent, and the composer is left empty.
    unawaited(entry.controller.send(prompt));
  }

  TextEditingController _draftFor(String taskId) =>
      _drafts.putIfAbsent(taskId, TextEditingController.new);

  TranscriptPlace _placeFor(String taskId) =>
      _places.putIfAbsent(taskId, TranscriptPlace.new);

  // ---------------------------------------------------------------------------
  // Opening tasks

  /// The bridge URL of [selection], for agents served by a bridge.
  String? _targetFor(MiniApp app, WorkspaceSelection? selection) {
    final spec = app.acp;
    if (spec == null ||
        selection == null ||
        BridgeAgent.forTransport(spec.transport) == null) {
      return null;
    }
    return AgentWorkspaceClient.withSelection(
      spec.target,
      cwd: selection.cwd,
      sessionId: selection.sessionId,
    );
  }

  /// Where a task of [app] starts when the user has not said: the workspace
  /// its mini app points at, or, when [ask] is set, one the user picks from
  /// what the agent remembers. Null when they backed out.
  Future<({WorkspaceSelection? selection, String? target})?> _startOf(
    MiniApp app, {
    required bool ask,
  }) async {
    final spec = app.acp;
    final workbench = _workbench;
    if (spec == null || workbench == null) return null;
    if (BridgeAgent.forTransport(spec.transport) == null) {
      return (selection: null, target: null);
    }
    final index = await workbench.loadIndex(app);
    if (!mounted) return null;
    final preset = Uri.tryParse(spec.target)?.queryParameters;
    final presetCwd = preset?['cwd'];
    final presetSession = preset?['session'];
    if (presetCwd != null && presetCwd.isNotEmpty) {
      // A saved mini app may already point at one workspace and one task.
      AgentWorkspaceInfo? workspace;
      for (final candidate in index?.workspaces ?? const []) {
        if (candidate.cwd == presetCwd) {
          workspace = candidate;
          break;
        }
      }
      String? taskTitle;
      for (final task in workspace?.sessions ?? const []) {
        if (task.id == presetSession) {
          taskTitle = task.title;
          break;
        }
      }
      return (
        selection: WorkspaceSelection(
          cwd: workspace?.cwd ?? presetCwd,
          workspaceName: workspace?.name ?? presetCwd.split('/').last,
          sessionId: presetSession,
          taskTitle: taskTitle,
        ),
        target: spec.target,
      );
    }
    if (ask && (index?.workspaces.isNotEmpty ?? false)) {
      final picked = await showWorkspacePicker(
        context,
        index: index!,
        activeCwd: workbench.activeTask?.controller.selection?.cwd,
      );
      if (!mounted) return null;
      // Backing out with nothing else to show leaves the workbench.
      if (picked == null) {
        if (workbench.registry.tasks.isEmpty) {
          Navigator.of(context).maybePop();
        }
        return null;
      }
      return (selection: picked, target: _targetFor(app, picked));
    }
    return (selection: null, target: null);
  }

  /// Opens the task the page was asked for, or asks which one. A task to
  /// pick up again that the agent no longer has is started over in its
  /// workspace: as far as can be told, which is not at all while the agent
  /// is out of reach, in which case it is asked for all the same.
  Future<void> _openFromStart(
    WorkbenchController workbench,
    MiniApp app,
  ) async {
    var selection = widget.initialSelection;
    final asked = selection;
    if (asked != null && asked.sessionId != null) {
      final index = await workbench.loadIndex(app);
      if (!mounted) return;
      // The catalog may be stale or temporarily incomplete. Never turn a
      // requested resume into a new session just because it is not listed;
      // let the bridge/agent return the real resume error instead.
      for (final workspace
          in index?.workspaces ?? const <AgentWorkspaceInfo>[]) {
        for (final task in workspace.sessions) {
          if (task.id != asked.sessionId) continue;
          selection = WorkspaceSelection(
            cwd: asked.cwd,
            workspaceName: asked.workspaceName,
            sessionId: asked.sessionId,
            taskTitle: task.title,
          );
        }
      }
    }
    await _openTask(app, selection: selection, prompt: widget.initialPrompt);
  }

  /// Adds a task of [app] and puts it in front. Without a [selection] the
  /// task starts where [app] points, or where the user picks.
  Future<void> _openTask(
    MiniApp app, {
    WorkspaceSelection? selection,
    String? prompt,
  }) async {
    final workbench = _workbench;
    if (workbench == null || app.acp == null) return;
    var target = _targetFor(app, selection);
    if (selection == null) {
      final start = await _startOf(app, ask: true);
      if (start == null || !mounted) return;
      selection = start.selection;
      target = start.target;
    }
    final entry = await workbench.registry.open(
      app,
      selection: selection,
      target: target,
    );
    if (!mounted) return;
    if (!workbench.showsAllAgents) workbench.showInSidebar(app);
    if (prompt != null && prompt.isNotEmpty) _pendingPrompts[entry.id] = prompt;
    _sendPendingPrompts();
  }

  /// Starts a task of [app] in the workspace that is in front, or in one the
  /// user picks when there is none.
  Future<void> _newTask(MiniApp app) async {
    final workbench = _workbench;
    if (workbench == null) return;
    final open = workbench.tasksOf(app);
    var latest = open.isEmpty ? null : open.first;
    for (final entry in open.skip(1)) {
      if (entry.lastUsed.isAfter(latest!.lastUsed)) latest = entry;
    }
    final inFront = workbench.activeTask;
    final current = inFront != null && inFront.controller.app.id == app.id
        ? inFront
        : latest;
    final selection = current?.controller.selection;
    if (selection == null) {
      await _openTask(app);
      return;
    }
    final fresh = WorkspaceSelection(
      cwd: selection.cwd,
      workspaceName: selection.workspaceName,
    );
    await _openTask(app, selection: fresh);
  }

  /// Starts a task of [app] in a workspace the user picks.
  Future<void> _pickWorkspace(MiniApp app) async {
    if (_picking) return;
    final spec = app.acp;
    final bridge = BridgeAgent.forTransport(spec?.transport);
    if (spec == null || bridge == null) return;
    _picking = true;
    try {
      final AgentWorkspaceIndex index;
      try {
        index = await AgentWorkspaceClient.fetch(spec.target, agent: bridge.id);
      } on Object catch (error) {
        if (!mounted) return;
        _say(TransportSecurity.redactText(error.toString()));
        return;
      }
      if (!mounted) return;
      final selection = await showWorkspacePicker(
        context,
        index: index,
        activeCwd: _workbench?.activeTask?.controller.selection?.cwd,
      );
      if (selection == null || !mounted) return;
      await _select(app, selection);
    } finally {
      _picking = false;
    }
  }

  /// Opens [selection] of [app]: in the task that already is it, else in a
  /// new one.
  Future<void> _select(MiniApp app, WorkspaceSelection selection) async {
    final workbench = _workbench;
    if (workbench == null) return;
    final open = workbench.registry.find(app, selection);
    if (open != null) {
      workbench.activateTask(open);
      return;
    }
    await _openTask(app, selection: selection);
  }

  void _openEntry(TaskEntry entry) => _workbench?.activateTask(entry);

  /// Closes the task for good; a task that still runs is stopped, so that is
  /// asked first.
  Future<void> _closeTask(TaskEntry entry) async {
    final workbench = _workbench;
    if (workbench == null) return;
    if (_wouldCutShort(entry.controller)) {
      final s = AppStrings.current;
      final agreed = await _confirm(
        title: s.t('workbench.closeTitle'),
        body: s.t('workbench.closeBody'),
        action: s.t('workbench.closeAction'),
      );
      if (!agreed || !mounted) return;
    }
    await workbench.registry.close(entry.id);
    _drafts.remove(entry.id)?.dispose();
    _places.remove(entry.id);
  }

  /// Starts the task over after it failed to connect. A task that never
  /// learned where it lives is told again.
  Future<void> _retry(TaskEntry entry) async {
    if (await entry.controller.retry()) return;
    if (!mounted) return;
    final app = entry.controller.app;
    final start = await _startOf(app, ask: false);
    if (start == null || !mounted) return;
    entry.controller.resetForRetry();
    await entry.controller.connect(
      selection: start.selection,
      target: start.target ?? _targetFor(app, start.selection),
    );
  }

  /// Asks for the bridge token again after the bridge refused the one sent.
  Future<void> _updateToken(TaskEntry entry) async {
    final spec = entry.controller.app.acp;
    final uri = spec == null ? null : Uri.tryParse(spec.target);
    if (spec == null || uri == null || uri.host.isEmpty) return;
    final token = await showBridgeTokenDialog(context, target: spec.target);
    if (token == null || !mounted) return;
    try {
      await BridgeCredentials.instance.save(uri, token);
    } on Object {
      if (!mounted) return;
      _say(AppStrings.current.t('bridge.tokenSaveFailed'));
      return;
    }
    if (!mounted) return;
    unawaited(Haptics.success());
    await _retry(entry);
  }

  // ---------------------------------------------------------------------------
  // Panels and tasks around the conversation

  void _showSubagent(TaskEntry entry, SubagentInfo subagent) {
    if (!useWorkspaceSplit(MediaQuery.sizeOf(context))) {
      // No panel to show it in: it opens on its own.
      unawaited(showSubagentDetails(context, subagent));
      return;
    }
    entry.controller.focusSubagent(subagent.id);
    _showSubagents();
  }

  /// Opens the subagents the rail folded into its "+N" chip.
  void _showAllSubagents(TaskEntry entry) {
    final items = entry.controller.subagents.items;
    if (items.isEmpty) return;
    if (!useWorkspaceSplit(MediaQuery.sizeOf(context))) {
      unawaited(showSubagentList(context, items));
      return;
    }
    // The first one the rail left out is the one asked for.
    entry.controller.focusSubagent(
      items.length > 3 ? items[3].id : items.last.id,
    );
    _showSubagents();
  }

  void _showSubagents() {
    final workbench = _workbench;
    if (workbench == null) return;
    final size = MediaQuery.sizeOf(context);
    // Beside two conversations the plan bar has given way: the panel under
    // them takes its turn.
    if (useAuxiliaryBar(size, split: workbench.splitShown(size))) {
      workbench.setLayout(
        (layout) => layout.copyWith(auxOpen: true, auxPane: 'subagents'),
      );
    } else {
      workbench.setLayout(
        (layout) => layout.copyWith(bottomOpen: true, bottomPane: 'subagents'),
      );
    }
  }

  /// Shows what the task the user is at has left of its context: in the bar
  /// beside the conversation, or on its own where there is none.
  void _showUsage() {
    final workbench = _workbench;
    if (workbench == null) return;
    final size = MediaQuery.sizeOf(context);
    final controller = workbench.currentTask(size)?.controller;
    if (controller == null) return;
    if (useAuxiliaryBar(size, split: workbench.splitShown(size))) {
      workbench.setLayout(
        (layout) => layout.copyWith(auxOpen: true, auxPane: 'usage'),
      );
      return;
    }
    final usage = controller.usage;
    if (usage == null) return;
    unawaited(
      showUsageSheet(
        context,
        contextUsed: usage.used,
        contextSize: usage.size,
        inputTokens: controller.turnInput,
        outputTokens: controller.turnOutput,
        totalTokens: controller.turnTotal,
        cachedReadTokens: controller.turnCachedRead,
        cachedWriteTokens: controller.turnCachedWrite,
        thoughtTokens: controller.turnThought,
      ),
    );
  }

  /// Shows the model and settings of [entry]: in the bar beside the
  /// conversation, or on their own where there is none.
  void _showSettings(TaskEntry entry) {
    final workbench = _workbench;
    if (workbench == null) return;
    final size = MediaQuery.sizeOf(context);
    if (useAuxiliaryBar(size, split: workbench.splitShown(size))) {
      workbench.setLayout(
        (layout) => layout.copyWith(auxOpen: true, auxPane: 'model'),
      );
      return;
    }
    unawaited(showTaskSettingsSheet(context, entry.controller));
  }

  void _showWaiting() {
    final workbench = _workbench;
    final waiting = workbench?.firstWaiting;
    if (workbench == null || waiting == null) return;
    workbench.activateTask(waiting);
  }

  // ---------------------------------------------------------------------------
  // Leaving

  /// Leaving ends every session, so a task that still runs is asked about.
  ///
  /// [home] leaves for the first screen instead of the one before.
  Future<void> _leave({bool home = false}) async {
    final restless = _workbench?.restlessTasks ?? 0;
    if (restless > 0 && !_leaving) {
      final s = AppStrings.current;
      final agreed = await _confirm(
        title: s.t('workbench.leaveTitle'),
        body: s.t('workbench.leaveBody', args: {'count': restless}),
        action: s.t('workbench.leaveAction'),
      );
      if (!agreed || !mounted) return;
    }
    _leaving = true;
    final navigator = Navigator.of(context);
    // Asked and agreed, or nothing to ask about: the way back is taken
    // directly, past the ask.
    if (home) {
      navigator.popUntil((route) => route.isFirst);
    } else if (navigator.canPop()) {
      navigator.pop();
    }
  }

  /// Opens the palette over whatever is in front, with every command the
  /// workbench has right now.
  void _showPalette() {
    final workbench = _workbench;
    if (workbench == null || !mounted) return;
    unawaited(
      showCommandPalette(
        context,
        _commands(workbench, MediaQuery.sizeOf(context)),
      ),
    );
  }

  /// What a key, the palette or the menu bar can make the workbench do now,
  /// in a window of [size].
  List<WorkbenchCommand> _commands(WorkbenchController workbench, Size size) =>
      workbenchCommands(workbench, _actions, size: size);

  /// Running a turn, or waiting for the user: what leaving or closing would
  /// cut short.
  bool _wouldCutShort(TaskController controller) =>
      controller.busy || controller.pendingApprovals.isNotEmpty;

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    final agreed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(AppStrings.current.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return agreed ?? false;
  }

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final workbench = _workbench;
    if (workbench == null || !_ready) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: AppBackground(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                const SizedBox(height: 16),
                Text(AppStrings.current.t('acp.starting')),
              ],
            ),
          ),
        ),
      );
    }
    final size = MediaQuery.sizeOf(context);
    final wide = useWorkspaceSplit(size);
    final commands = _commands(workbench, size);
    // The keys and the menu bar offer the same commands as the palette.
    return WorkbenchMenuBar(
      commands: commands,
      onPalette: () => unawaited(showCommandPalette(context, commands)),
      child: CallbackShortcuts(
        bindings: {
          WorkbenchMenuBar.paletteKey: () =>
              unawaited(showCommandPalette(context, commands)),
          for (final command in commands)
            if (command.shortcut != null && command.run != null)
              command.shortcut!: command.run!,
        },
        child: FocusScope(
          node: _keys,
          autofocus: true,
          child: PopScope(
            canPop: workbench.restlessTasks == 0,
            onPopInvokedWithResult: (didPop, result) {
              if (!didPop) unawaited(_leave());
            },
            child: wide
                ? WideWorkbenchShell(
                    key: const ValueKey('workbench-wide'),
                    workbench: workbench,
                    actions: _actions,
                    resources: _resources,
                  )
                : CompactWorkbenchShell(
                    key: const ValueKey('workbench-compact'),
                    workbench: workbench,
                    actions: _actions,
                    resources: _resources,
                  ),
          ),
        ),
      ),
    );
  }
}
