import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:highlight/highlight.dart' as hl;

import '../l10n/app_strings.dart';
import '../ui/adaptive_layout.dart';
import '../ui/app_background.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';
import '../ui/haptics.dart';
import '../workbench/chat_item.dart';
import '../workbench/task_controller.dart';
import '../models/mini_app.dart';
import '../models/subagent.dart';
import '../services/acp_session.dart';
import '../services/bridge_credentials.dart';
import '../services/agent_workspaces.dart';
import '../services/bridge_agents.dart';
import '../services/transport_security.dart';
import '../widgets/diff_view.dart';
import '../widgets/agent_sidebar.dart';
import '../widgets/plan_floating_list.dart';
import '../widgets/remote_image.dart';
import '../widgets/subagent_detail.dart';
import '../widgets/subagent_rail.dart';
import '../widgets/usage_sheet.dart';
import '../widgets/workspace_panel.dart';
import 'add_dialogs.dart' show showBridgeTokenDialog;
import 'workspace_picker_sheet.dart';

part 'acp_chat_cards.dart';

const _demoSubagents = bool.fromEnvironment('DEMO_SUBAGENTS');
const _demoOpenSubagent = bool.fromEnvironment('DEMO_OPEN_SUBAGENT');
const _demoUsageSheet = bool.fromEnvironment('DEMO_USAGE_SHEET');

class AcpMiniAppPage extends StatefulWidget {
  const AcpMiniAppPage({super.key, required this.app, this.initialPrompt});

  final MiniApp app;
  final String? initialPrompt;

  /// Replaces the real agents while the page is under test.
  @visibleForTesting
  static AgentSessionFactory? debugSessionFactory;

  @override
  State<AcpMiniAppPage> createState() => _AcpMiniAppPageState();
}

class _AcpMiniAppPageState extends State<AcpMiniAppPage> {
  late final TaskController _task;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final _highlighter = _HighlightHighlighter(githubTheme);

  bool? _sidebarExpandedOverride;
  int _connectEpoch = 0;
  bool _pickingWorkspace = false;
  bool _nearBottom = true;
  bool _hasNewBelow = false;
  int _scrollGeneration = 0;
  bool _scrollScheduled = false;
  bool _demoUsagePending = _demoUsageSheet;

  @override
  void initState() {
    super.initState();
    _task = TaskController(
      app: widget.app,
      sessionFactory: AcpMiniAppPage.debugSessionFactory,
    )..onScrollToBottom = _scrollToBottom;
    _task.addListener(_onTaskChanged);
    _scroll.addListener(_onScroll);
    if (_demoSubagents) {
      _seedDemoSubagents();
      if (_demoOpenSubagent) {
        Future<void>.delayed(const Duration(milliseconds: 900), () {
          if (!mounted) return;
          final items = _task.subagents.items;
          if (items.isNotEmpty) {
            unawaited(showSubagentDetails(context, items.first));
          }
        });
      }
    }
    unawaited(_connect());
  }

  /// Anything the task changed is something the view shows.
  void _onTaskChanged() {
    if (!mounted) return;
    setState(() {});
    if (_demoUsagePending && _task.usage != null) {
      _demoUsagePending = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openUsage();
      });
    }
  }

  /// Tracks whether the user is reading the tail of the conversation. While
  /// they are scrolled up, incoming events must not yank the viewport away.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final near = position.maxScrollExtent - position.pixels < 72;
    if (near == _nearBottom) return;
    setState(() {
      _nearBottom = near;
      if (near) _hasNewBelow = false;
    });
  }

  /// Opens the task to show: the one the app already points at, the one the
  /// user picks, or none, in which case the agent decides.
  Future<void> _connect({WorkspaceSelection? selection}) async {
    final epoch = ++_connectEpoch;
    _task.resetConnection();
    try {
      final spec = widget.app.acp;
      final bridge = BridgeAgent.forTransport(spec?.transport);
      var stepSelection = selection;
      String? stepTarget;

      if (bridge != null) {
        final presetUri = Uri.tryParse(spec!.target);
        final presetCwd = presetUri?.queryParameters['cwd'];
        final presetSession = presetUri?.queryParameters['session'];

        if (stepSelection == null &&
            presetCwd != null &&
            presetCwd.isNotEmpty) {
          // A saved mini app may already point at one workspace/task.
          stepTarget = spec.target;
          try {
            final index = await AgentWorkspaceClient.fetch(
              spec.target,
              agent: bridge.id,
            );
            _task.workspaceIndex = index;
            AgentWorkspaceInfo? workspace;
            for (final candidate in index.workspaces) {
              if (candidate.cwd == presetCwd) {
                workspace = candidate;
                break;
              }
            }
            String? taskTitle;
            if (workspace != null && presetSession != null) {
              for (final task in workspace.sessions) {
                if (task.id == presetSession) {
                  taskTitle = task.title;
                  break;
                }
              }
            }
            stepSelection = WorkspaceSelection(
              cwd: workspace?.cwd ?? presetCwd,
              workspaceName: workspace?.name ?? presetCwd.split('/').last,
              sessionId: presetSession,
              taskTitle: taskTitle,
            );
          } on Object {
            stepSelection = WorkspaceSelection(
              cwd: presetCwd,
              workspaceName: presetCwd.split('/').last,
              sessionId: presetSession,
            );
          }
          if (!mounted) return;
        } else if (stepSelection == null) {
          AgentWorkspaceIndex? index;
          try {
            index = await AgentWorkspaceClient.fetch(
              spec.target,
              agent: bridge.id,
            );
          } on Object {
            // Older bridge without /workspaces: connect straight to its URL.
            index = null;
          }
          if (!mounted) return;
          _task.workspaceIndex = index;
          if (index != null && index.workspaces.isNotEmpty) {
            final picked = await showWorkspacePicker(
              context,
              index: index,
              activeCwd: _task.selection?.cwd,
            );
            if (!mounted) return;
            if (picked == null) {
              // Backing out of the workspace picker returns to the list.
              Navigator.of(context).maybePop();
              return;
            }
            stepSelection = picked;
          }
        }
        if (stepSelection != null && stepTarget == null) {
          stepTarget = AgentWorkspaceClient.withSelection(
            spec.target,
            cwd: stepSelection.cwd,
            sessionId: stepSelection.sessionId,
          );
        }
      }

      if (!mounted || epoch != _connectEpoch) return;
      await _task.connect(selection: stepSelection, target: stepTarget);
      if (!mounted || epoch != _connectEpoch || _task.session == null) return;
      final initialPrompt = widget.initialPrompt;
      if (initialPrompt != null && initialPrompt.isNotEmpty) {
        _input.text = initialPrompt;
        unawaited(_send());
      }
    } on Object catch (error) {
      if (!mounted || epoch != _connectEpoch) return;
      _task.failConnecting(error);
    }
  }

  /// Starts over after a failed connection: the transcript and every derived
  /// list belong to the attempt that failed.
  Future<void> _retry() async {
    _task.resetForRetry();
    await _connect();
  }

  /// Asks for the bridge token again after the bridge refused the one sent.
  Future<void> _updateBridgeToken() async {
    final spec = widget.app.acp;
    final uri = spec == null ? null : Uri.tryParse(spec.target);
    if (spec == null || uri == null || uri.host.isEmpty) return;
    final token = await showBridgeTokenDialog(context, target: spec.target);
    if (token == null || !mounted) return;
    try {
      await BridgeCredentials.instance.save(uri, token);
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppStrings.current.t('bridge.tokenSaveFailed'))),
      );
      return;
    }
    if (!mounted) return;
    unawaited(Haptics.success());
    await _retry();
  }

  Future<void> _switchWorkspace() async {
    if (_pickingWorkspace) return;
    final spec = widget.app.acp;
    final bridge = BridgeAgent.forTransport(spec?.transport);
    if (spec == null || bridge == null) return;
    _pickingWorkspace = true;
    try {
      AgentWorkspaceIndex index;
      try {
        index = await AgentWorkspaceClient.fetch(spec.target, agent: bridge.id);
      } on Object catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(TransportSecurity.redactText(error.toString())),
          ),
        );
        return;
      }
      if (!mounted) return;
      _task.workspaceIndex = index;
      final selection = await showWorkspacePicker(
        context,
        index: index,
        activeCwd: _task.selection?.cwd,
      );
      if (selection == null || !mounted) return;
      await _task.open(selection);
    } finally {
      _pickingWorkspace = false;
    }
  }

  /// Switches to a workspace/task from the wide sidebar.
  Future<void> _openSelection(WorkspaceSelection selection) =>
      _task.open(selection);

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || !_task.canSend) return;
    setState(_input.clear);
    await _task.send(text);
  }

  Future<void> _stop() => _task.stop();

  Future<void> _respondPermission(ChatItem item, AcpPermissionOption option) =>
      _task.respondPermission(item, option);

  Future<void> _cancelPermission(ChatItem item) => _task.cancelPermission(item);

  void _scrollToBottom({bool force = false}) {
    if (!force && !_nearBottom) {
      if (!_hasNewBelow) setState(() => _hasNewBelow = true);
      return;
    }
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    final generation = ++_scrollGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scroll.hasClients || generation != _scrollGeneration) {
        return;
      }
      // Do not yank the viewport if the user scrolled up meanwhile.
      if (!_nearBottom) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
      Future<void>.delayed(const Duration(milliseconds: 240), () {
        if (!mounted ||
            !_scroll.hasClients ||
            generation != _scrollGeneration ||
            !_nearBottom) {
          return;
        }
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    });
  }

  void _jumpToLatest() {
    unawaited(Haptics.tap());
    setState(() {
      _hasNewBelow = false;
      _nearBottom = true;
    });
    _scrollToBottom(force: true);
  }

  @override
  void dispose() {
    _connectEpoch += 1;
    _task
      ..removeListener(_onTaskChanged)
      ..onScrollToBottom = null;
    _input.dispose();
    _scroll.dispose();
    unawaited(_task.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: AppBackground(
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = useWorkspaceSplit(MediaQuery.sizeOf(context));
              // With the keyboard up on a short phone the fixed header can be
              // taller than the whole body. Collapse it so the timeline and
              // composer keep a usable height instead of overflowing.
              final compact = constraints.maxHeight < 420;
              final chat = Column(
                children: [
                  Expanded(child: _buildTimeline(wide)),
                  _buildComposer(compact: compact),
                ],
              );
              if (!wide) {
                return Column(
                  children: [
                    if (!compact) _header(context),
                    Expanded(child: chat),
                  ],
                );
              }
              final snapshot = _task.workspaceSnapshot;
              final operations = _task.operations;
              final canExpandSidebar = constraints.maxWidth >= 1040;
              final autoExpanded = constraints.maxWidth >= 1180;
              final sidebarExpanded =
                  canExpandSidebar &&
                  (_sidebarExpandedOverride ?? autoExpanded);
              final panelWidth = (constraints.maxWidth * 0.36)
                  .clamp(300.0, 500.0)
                  .toDouble();
              final current = _task.selection;
              return Row(
                children: [
                  AgentSidebar(
                    agentName: widget.app.name,
                    accentHex: widget.app.accentHex,
                    connected: _task.session != null,
                    expanded: sidebarExpanded,
                    canExpand: canExpandSidebar,
                    index: _task.workspaceIndex,
                    selection: current,
                    onToggle: () => setState(
                      () => _sidebarExpandedOverride = !sidebarExpanded,
                    ),
                    onBack: () => Navigator.of(context).pop(),
                    onHome: () =>
                        Navigator.of(context)
                            .popUntil((route) => route.isFirst),
                    onNewTask: () {
                      if (current == null) {
                        unawaited(_switchWorkspace());
                        return;
                      }
                      unawaited(
                        _openSelection(
                          WorkspaceSelection(
                            cwd: current.cwd,
                            workspaceName: current.workspaceName,
                          ),
                        ),
                      );
                    },
                    onPickWorkspace: () => unawaited(_switchWorkspace()),
                    onSelectWorkspace: (workspace) => unawaited(
                      _openSelection(
                        WorkspaceSelection(
                          cwd: workspace.cwd,
                          workspaceName: workspace.name,
                        ),
                      ),
                    ),
                    onSelectTask: (workspace, task) => unawaited(
                      _openSelection(
                        WorkspaceSelection(
                          cwd: workspace.cwd,
                          workspaceName: workspace.name,
                          sessionId: task.id,
                          taskTitle: task.title,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        if (!compact) _header(context),
                        Expanded(child: chat),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: panelWidth,
                    child: WorkspacePanel(
                      files: snapshot.files,
                      operations: operations,
                      subagents: _task.subagents.items,
                      focusedSubagentId: _task.focusedSubagentId,
                      focusRevision: _task.focusRevision,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Dev-only fixture for layout screenshots (`--dart-define=DEMO_SUBAGENTS`).
  void _seedDemoSubagents() {
    _task.subagents
      ..apply(
        const AcpToolCall(
          toolCallId: 'demo-subagent-1',
          title: 'Task',
          status: 'inProgress',
          kind: 'task',
          rawInput: {
            'description': 'Audit the auth flow',
            'prompt':
                'Read lib/services/auth.dart and report permission risks.',
            'subagent_type': 'explore',
            'model': 'haiku',
          },
        ),
      )
      ..apply(
        const AcpToolCall(
          toolCallId: 'demo-subagent-2',
          title: 'Task',
          status: 'completed',
          kind: 'task',
          rawInput: {
            'description': 'Review the workspace patch',
            'prompt': 'Review the diff and flag regressions.',
            'subagent_type': 'review',
          },
          rawOutput: {'result': 'No critical issues. Two nits in the tests.'},
        ),
      )
      ..apply(
        const AcpToolCall(
          toolCallId: 'demo-subagent-3',
          title: 'Delegate to test runner',
          status: 'failed',
          kind: 'delegate',
          rawInput: {
            'prompt': 'Run the integration suite.',
            'agent_type': 'tester',
          },
          rawOutput: {
            'result': 'Timed out after 120s waiting for the simulator.',
          },
        ),
      );
  }

  void _openUsage() {
    final usage = _task.usage;
    if (usage == null) return;
    unawaited(
      showUsageSheet(
        context,
        contextUsed: usage.used,
        contextSize: usage.size,
        inputTokens: _task.turnInput,
        outputTokens: _task.turnOutput,
        totalTokens: _task.turnTotal,
        cachedReadTokens: _task.turnCachedRead,
        cachedWriteTokens: _task.turnCachedWrite,
        thoughtTokens: _task.turnThought,
      ),
    );
  }

  void _openSubagent(SubagentInfo subagent, bool wide) {
    if (wide) {
      // The right pane already owns the detail view; focus its card instead
      // of opening a second overlay.
      _task.focusSubagent(subagent.id);
      return;
    }
    unawaited(showSubagentDetails(context, subagent));
  }

  /// Opens the subagents the rail folded into its "+N" chip: wide layouts
  /// list them all in the workspace pane, so the first one left out is
  /// focused there; phones get a list of their own.
  void _openAllSubagents(bool wide) {
    final items = _task.subagents.items;
    if (items.isEmpty) return;
    if (wide) {
      _task.focusSubagent(items.length > 3 ? items[3].id : items.last.id);
      return;
    }
    unawaited(showSubagentList(context, items));
  }

  static String _hostLabel(String target) {
    final uri = Uri.tryParse(target);
    if (uri == null || uri.host.isEmpty) return target;
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    final spec = widget.app.acp;
    final remote =
        spec != null &&
        (spec.transport == AcpTransportKind.websocket ||
            spec.transport == AcpTransportKind.http ||
            BridgeAgent.forTransport(spec.transport) != null);
    final remoteHost = remote ? _hostLabel(spec.target) : null;
    String? stepLabel;
    if (BridgeAgent.forTransport(spec?.transport) != null &&
        _task.selection != null) {
      final selection = _task.selection!;
      stepLabel = selection.sessionId == null
          ? '${selection.workspaceName} · $remoteHost'
          : '${selection.workspaceName} · '
                '${selection.taskTitle ?? selection.sessionId}';
    }
    final workspace =
        spec?.cwd ??
        stepLabel ??
        remoteHost ??
        Platform.environment['HOME'] ??
        Directory.current.path;
    final connected = _task.session != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Row(
        children: [
          IconOrb(
            icon: Icons.arrow_back_ios_new_rounded,
            onPressed: () => Navigator.of(context).pop(),
            tooltip: AppStrings.current.t('common.back'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.app.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusPill(
                      label: connected
                          ? AppStrings.current.t('acp.connected')
                          : AppStrings.current.t('acp.disconnected'),
                      color: connected
                          ? AppColors.teal
                          : theme.colorScheme.outline,
                    ),
                    if (_task.usage != null)
                      Tooltip(
                        message: AppStrings.current.t('usage.title'),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(99),
                          onTap: _openUsage,
                          child: StatusPill(
                            label:
                                '${AppStrings.current.t('usage.remaining')} '
                                '${formatTokenCount((_task.usage!.size - _task.usage!.used).clamp(0, _task.usage!.size))}',
                            color:
                                _task.usage!.size > 0 &&
                                    _task.usage!.used / _task.usage!.size > 0.8
                                ? AppColors.amber
                                : theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(
                        workspace,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (BridgeAgent.forTransport(spec?.transport) != null &&
              !_task.connecting)
            IconOrb(
              icon: Icons.folder_open_rounded,
              onPressed: _switchWorkspace,
              tooltip: AppStrings.current.t('workspace.chooseWorkspace'),
            ),
          if (_task.busy)
            IconOrb(
              icon: Icons.stop_rounded,
              onPressed: _stop,
              tooltip: AppStrings.current.t('common.stop'),
            ),
        ],
      ),
    );
  }

  Widget _buildTimeline(bool wide) {
    if (_task.connecting) {
      final theme = Theme.of(context);
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(AppStrings.current.t('acp.starting')),
              if (_task.slowStart) ...[
                const SizedBox(height: 8),
                Text(
                  AppStrings.current.t('acp.slowStart'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (_task.error != null) {
      final theme = Theme.of(context);
      return SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SurfaceCard(
              color: theme.colorScheme.errorContainer,
              borderColor: theme.colorScheme.error.withValues(alpha: 0.3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 36,
                    color: theme.colorScheme.error,
                  ),
                  const SizedBox(height: 12),
                  Text(_task.error!, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  if (_task.authRejected) ...[
                    FilledButton.tonal(
                      onPressed: _updateBridgeToken,
                      child: Text(AppStrings.current.t('acp.updateToken')),
                    ),
                    const SizedBox(height: 8),
                  ],
                  FilledButton(
                    onPressed: () => unawaited(_retry()),
                    child: Text(AppStrings.current.t('common.retry')),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final visible = wide
        ? _task.items.where((item) => item.kind != ChatItemKind.plan).toList()
        : _task.items;
    final hasContent = visible.any((item) => item.kind != ChatItemKind.system);
    final plan = _task.workspaceSnapshot.plan;
    final subagents = _task.subagents.items;
    if (!hasContent && plan.isEmpty && subagents.isEmpty) {
      return _emptyConversation();
    }
    var topPadding = plan.isEmpty ? 8.0 : 56.0;
    if (subagents.isNotEmpty) {
      final limit = wide ? 3 : 4;
      // Rows are 44pt with a 6pt gap, and a "+N" chip adds one.
      final rows =
          (subagents.length > limit ? limit : subagents.length) +
          (subagents.length > limit ? 1 : 0);
      final needed = (plan.isEmpty ? 8.0 : 56.0) + rows * 50.0 + 2;
      if (needed > topPadding) topPadding = needed;
    }
    return Stack(
      children: [
        Positioned.fill(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => FocusScope.of(context).unfocus(),
                child: ListView.builder(
                  controller: _scroll,
                  padding: EdgeInsets.fromLTRB(18, topPadding, 18, 12),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: visible.length,
                  itemBuilder: (context, index) =>
                      _itemWidget(visible[index], wide),
                ),
              ),
            ),
          ),
        ),
        if (!hasContent) Positioned.fill(child: _emptyConversation()),
        Positioned.fill(child: PlanFloatingList(plan: plan)),
        Positioned(
          top: plan.isEmpty ? 8 : 56,
          right: 14,
          child: SubagentRail(
            subagents: subagents,
            compact: !wide,
            onSelect: (subagent) => _openSubagent(subagent, wide),
            onShowAll: () => _openAllSubagents(wide),
          ),
        ),
        Positioned(right: 16, bottom: 12, child: _jumpToLatestButton()),
      ],
    );
  }

  Widget _jumpToLatestButton() {
    final theme = Theme.of(context);
    return AnimatedSlide(
      offset: _nearBottom ? const Offset(0, 0.35) : Offset.zero,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: AnimatedOpacity(
        opacity: _nearBottom ? 0 : 1,
        duration: const Duration(milliseconds: 160),
        child: IgnorePointer(
          ignoring: _nearBottom,
          child: Material(
            color: theme.colorScheme.surface,
            elevation: 4,
            shadowColor: Colors.black26,
            shape: StadiumBorder(
              side: BorderSide(
                color: theme.colorScheme.outline.withValues(alpha: 0.7),
              ),
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: _jumpToLatest,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.arrow_downward_rounded, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      AppStrings.current.t('acp.jumpToLatest'),
                      style: theme.textTheme.labelMedium,
                    ),
                    if (_hasNewBelow) ...[
                      const SizedBox(width: 7),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: AppColors.cyan,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyConversation() {
    final theme = Theme.of(context);
    final prompts = [
      AppStrings.current.t('acp.suggest1'),
      AppStrings.current.t('acp.suggest2'),
      AppStrings.current.t('acp.suggest3'),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ShellMark(size: 44),
            const SizedBox(height: 16),
            Text(
              AppStrings.current.t('acp.emptyTitle'),
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              AppStrings.current.t('acp.emptyBody'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final prompt in prompts)
                  ActionChip(
                    label: Text(prompt),
                    onPressed: () {
                      _input.text = prompt;
                      unawaited(_send());
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _markdown(String text) => MarkdownBody(
    data: text,
    selectable: true,
    shrinkWrap: true,
    syntaxHighlighter: _highlighter,
    imageBuilder: (uri, title, alt) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: RemoteImage(uri: uri, fallback: (context) => _blockedImage(alt)),
      ),
    ),
  );

  Widget _blockedImage(String? alt) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.image_not_supported_outlined,
            size: 16,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              alt == null || alt.isEmpty
                  ? AppStrings.current.t('acp.tool')
                  : alt,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComposer({bool compact = false}) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
            decoration: BoxDecoration(
              color: theme.brightness == Brightness.dark
                  ? const Color(0xFF171D2B).withValues(alpha: 0.96)
                  : theme.colorScheme.surface.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: theme.colorScheme.outline.withValues(alpha: 0.75),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: theme.brightness == Brightness.dark ? 0.3 : 0.06,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    minLines: 1,
                    maxLines: compact ? 2 : 5,
                    textInputAction: TextInputAction.newline,
                    enabled: _task.session != null,
                    decoration: InputDecoration(
                      hintText: AppStrings.current.t('acp.composerHint'),
                      filled: false,
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _input,
                  builder: (context, value, _) {
                    final sendEnabled =
                        _task.session != null &&
                        !_task.busy &&
                        value.text.trim().isNotEmpty;
                    return Semantics(
                      button: true,
                      enabled: sendEnabled,
                      label: AppStrings.current.t('common.send'),
                      child: ClipOval(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: sendEnabled
                                ? const LinearGradient(
                                    colors: [AppColors.violet, AppColors.cyan],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  )
                                : null,
                            color: sendEnabled
                                ? null
                                : theme.colorScheme.surfaceContainerHighest,
                            shape: BoxShape.circle,
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: sendEnabled ? _send : null,
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 20,
                                  color: sendEnabled
                                      ? Colors.white
                                      : theme.colorScheme.onSurface.withValues(
                                          alpha: 0.35,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _JsonBlock extends StatelessWidget {
  const _JsonBlock({required this.label, required this.value});

  final String label;
  final Object? value;

  /// What a text layer can lay out without a stall. A longer value is shown
  /// cut.
  static const _maxChars = 20000;

  /// A structure past this estimate is not formatted at all: encoding it
  /// would build a string the UI then throws away.
  static const _formatBudget = 1024 * 1024;

  @override
  Widget build(BuildContext context) {
    final shown = _displayText();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(
                shown.text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ),
          if (shown.truncated) ...[
            const SizedBox(height: 4),
            Text(
              AppStrings.current.t('acp.valueTruncated'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ],
        ],
      ),
    );
  }

  ({String text, bool truncated}) _displayText() {
    final s = AppStrings.current;
    final value = this.value;
    if (value is String) return _cut(value);
    if (!_withinBudget(value)) {
      return (text: s.t('acp.valueTooLarge'), truncated: true);
    }
    try {
      return _cut(const JsonEncoder.withIndent('  ').convert(value));
    } on Object {
      // Not encodable after all: show what Dart makes of it.
      return _cut('$value');
    }
  }

  static ({String text, bool truncated}) _cut(String text) {
    if (text.length <= _maxChars) return (text: text, truncated: false);
    var end = _maxChars;
    // Never split a surrogate pair in half.
    if ((text.codeUnitAt(end - 1) & 0xFC00) == 0xD800) end--;
    return (text: text.substring(0, end), truncated: true);
  }

  /// Walks [value] until it is certainly within the budget, or past it.
  static bool _withinBudget(Object? value) {
    var budget = _formatBudget;
    bool walk(Object? node, int depth) {
      if (depth > 40) return false;
      switch (node) {
        case String text:
          budget -= text.length + 2;
        case Map map:
          budget -= 2 + map.length * 2;
          if (budget < 0) return false;
          for (final entry in map.entries) {
            if (!walk(entry.key, depth + 1) || !walk(entry.value, depth + 1)) {
              return false;
            }
          }
        case List list:
          budget -= 2 + list.length * 2;
          if (budget < 0) return false;
          for (final item in list) {
            if (!walk(item, depth + 1)) return false;
          }
        case null || num _ || bool _:
          budget -= 8;
        default:
          // Encoded through toJson or toString, whichever the encoder finds.
          budget -= 16;
      }
      return budget >= 0;
    }

    return walk(value, 0);
  }
}

class _HighlightHighlighter extends SyntaxHighlighter {
  _HighlightHighlighter(this.theme);

  final Map<String, TextStyle> theme;
  final Map<String, TextSpan> _cache = {};
  int _cacheChars = 0;

  @override
  TextSpan format(String source) {
    if (source.length > 20000) {
      // A huge tool dump is not worth auto-detecting and tokenizing on every
      // rebuild; show it as plain monospace text.
      return TextSpan(
        text: source,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
      );
    }
    final cached = _cache[source];
    if (cached != null) return cached;
    final result = hl.highlight.parse(source, autoDetection: true);
    final nodes = result.nodes;
    final span = nodes == null
        ? TextSpan(text: source)
        : TextSpan(
            children: _convert(nodes),
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          );
    _cache[source] = span;
    _cacheChars += source.length;
    while (_cache.length > 64 || _cacheChars > 200000) {
      final oldest = _cache.keys.first;
      _cacheChars -= oldest.length;
      _cache.remove(oldest);
    }
    return span;
  }

  List<TextSpan> _convert(List<hl.Node> nodes) {
    final spans = <TextSpan>[];
    for (final node in nodes) {
      if (node.value != null) {
        final classes = (node.className ?? '')
            .split(' ')
            .where((value) => value.isNotEmpty);
        TextStyle? style;
        for (final className in classes) {
          final candidate = theme[className];
          if (candidate != null) {
            style = style == null ? candidate : style.merge(candidate);
          }
        }
        spans.add(TextSpan(text: node.value, style: style));
      } else if (node.children != null) {
        spans.add(TextSpan(children: _convert(node.children!)));
      }
    }
    return spans;
  }
}
