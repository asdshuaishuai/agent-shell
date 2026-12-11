import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:acp_dart/acp_dart.dart' show RequestError;
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:highlight/highlight.dart' as hl;

import '../a2ui/agent_catalog.dart';
import '../l10n/app_strings.dart';
import '../ui/adaptive_layout.dart';
import '../ui/app_background.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';
import '../ui/haptics.dart';
import '../models/mini_app.dart';
import '../models/subagent.dart';
import '../services/acp_session.dart';
import '../services/bridge_credentials.dart';
import '../services/step_session.dart';
import '../services/live_activity_service.dart';
import '../services/agent_workspaces.dart';
import '../services/bridge_agents.dart';
import '../services/subagent_tracker.dart';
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

/// Opens the session of a task for [app], on [target] when the caller picked
/// a specific workspace.
typedef AgentSessionFactory = Future<AgentSession> Function(
  MiniApp app,
  String? target,
);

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

enum _ItemKind {
  user,
  agent,
  thought,
  system,
  notice,
  tool,
  plan,
  a2ui,
  permission,
  error,
  image,
  resource,
}

class _ChatItem {
  _ChatItem({
    required this.kind,
    this.text = '',
    this.toolId,
    this.title,
    this.status,
    this.toolKind,
    this.rawInput,
    this.rawOutput,
    this.diffs = const [],
    this.toolTexts = const [],
    this.plan = const [],
    this.images = const [],
    this.resources = const [],
    this.surface,
    this.permission,
    this.image,
    this.resource,
  });

  final _ItemKind kind;
  String text;
  final String? toolId;
  String? title;
  String? status;
  String? toolKind;
  Object? rawInput;
  Object? rawOutput;
  List<AcpDiff> diffs;
  List<String> toolTexts;
  List<AcpPlanEntry> plan;
  List<AcpImage> images;
  List<AcpResource> resources;
  final SurfaceModel<ComponentImplementation>? surface;
  final AcpPermissionRequest? permission;
  final AcpImage? image;
  final AcpResource? resource;
  String? resolvedOption;
  bool resolvingPermission = false;

  factory _ChatItem.user(String text) =>
      _ChatItem(kind: _ItemKind.user, text: text);

  factory _ChatItem.agent(String text) =>
      _ChatItem(kind: _ItemKind.agent, text: text);

  factory _ChatItem.thought(String text) =>
      _ChatItem(kind: _ItemKind.thought, text: text);

  factory _ChatItem.system(String text) =>
      _ChatItem(kind: _ItemKind.system, text: text);

  factory _ChatItem.notice(String text) =>
      _ChatItem(kind: _ItemKind.notice, text: text);

  factory _ChatItem.error(String text) =>
      _ChatItem(kind: _ItemKind.error, text: text);

  factory _ChatItem.tool(AcpToolCall event) => _ChatItem(
    kind: _ItemKind.tool,
    toolId: event.toolCallId,
    title: event.title,
    status: event.status,
    toolKind: event.kind,
    rawInput: event.rawInput,
    rawOutput: event.rawOutput,
    diffs: event.diffs,
    toolTexts: event.texts,
    images: event.images,
    resources: event.resources,
  );

  factory _ChatItem.plan(List<AcpPlanEntry> entries) =>
      _ChatItem(kind: _ItemKind.plan, plan: entries);

  factory _ChatItem.a2ui(SurfaceModel<ComponentImplementation> surface) =>
      _ChatItem(kind: _ItemKind.a2ui, surface: surface);

  factory _ChatItem.permission(AcpPermissionRequest request) =>
      _ChatItem(kind: _ItemKind.permission, permission: request);

  factory _ChatItem.image(AcpImage image) =>
      _ChatItem(kind: _ItemKind.image, image: image);

  factory _ChatItem.resource(AcpResource resource) =>
      _ChatItem(kind: _ItemKind.resource, resource: resource);
}

class _AcpMiniAppPageState extends State<AcpMiniAppPage> {
  final List<_ChatItem> _items = [];
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final _highlighter = _HighlightHighlighter(githubTheme);

  late MessageProcessor<ComponentImplementation> _a2ui;
  Subscription? _surfaceCreatedSub;
  Subscription? _surfaceDeletedSub;
  AgentSession? _session;
  StreamSubscription<AcpEvent>? _subscription;
  WorkspaceSelection? _workspaceSelection;
  AgentWorkspaceIndex? _workspaceIndex;
  final SubagentTracker _subagents = SubagentTracker();
  String? _focusedSubagentId;

  /// Bumped with every focus request from the rail, see [WorkspacePanel].
  int _subagentFocusRevision = 0;

  static const _maxTranscriptItems = 500;

  /// Text the transcript may hold in total, in characters. Past it whole
  /// turns are left out, oldest first, and a notice says how many.
  static const _maxTranscriptChars = 400000;

  /// Items left out by [_trimTranscript] since the transcript was last
  /// cleared. While this is above zero the first item is the notice.
  int _omittedItems = 0;
  bool? _sidebarExpandedOverride;
  int _connectEpoch = 0;
  bool _switchingTask = false;
  bool _pickingWorkspace = false;
  bool _disposed = false;
  bool _connecting = true;

  /// Said in the timeline once a StepCode start has outlasted this. The wait
  /// is usually an MCP server connecting; see where the timer is started.
  static const _slowStartAfter = Duration(seconds: 8);
  Timer? _slowStartTimer;
  bool _slowStart = false;
  bool _busy = false;
  bool _streaming = false;
  bool _nearBottom = true;
  bool _hasNewBelow = false;
  String? _error;

  /// The bridge answered 401/403: the token is missing or no longer valid,
  /// which the user can fix in place instead of re-adding the app.
  bool _authRejected = false;
  AcpUsage? _usage;
  int _turnInput = 0;
  int _turnOutput = 0;
  int _turnTotal = 0;
  int _turnCachedRead = 0;
  int _turnCachedWrite = 0;
  int _turnThought = 0;
  bool _demoUsagePending = _demoUsageSheet;
  int _workspaceRevision = 0;
  int _workspaceCachedRevision = -1;
  List<WorkspaceFileChange> _workspaceFilesCache = const [];
  List<AcpPlanEntry> _workspacePlanCache = const [];
  final Map<String, ({AcpDiff diff, WorkspaceFileChange change})>
  _workspaceFileCache = {};
  int _operationsCachedRevision = -1;
  List<WorkspaceOperation> _operationsCache = const [];
  final Set<String> _pendingApprovalIds = {};
  final List<({bool thought, String text})> _pendingChunks = [];
  Timer? _textFlushTimer;
  bool _textFlushScheduled = false;
  int _scrollGeneration = 0;
  bool _scrollScheduled = false;

  @override
  void initState() {
    super.initState();
    _initA2ui();
    _scroll.addListener(_onScroll);
    if (_demoSubagents) {
      _seedDemoSubagents();
      if (_demoOpenSubagent) {
        Future<void>.delayed(const Duration(milliseconds: 900), () {
          if (!mounted) return;
          final items = _subagents.items;
          if (items.isNotEmpty) {
            unawaited(showSubagentDetails(context, items.first));
          }
        });
      }
    }
    unawaited(_connect());
  }

  void _initA2ui() {
    _a2ui = MessageProcessor<ComponentImplementation>(
      catalogs: [basicCatalog(), agentCatalog()],
    );
    _surfaceCreatedSub = _a2ui.model.onSurfaceCreated.subscribe((surface) {
      if (!mounted || _disposed) return;
      setState(() => _items.add(_ChatItem.a2ui(surface)));
      _scrollToBottom();
    });
    _surfaceDeletedSub = _a2ui.model.onSurfaceDeleted.subscribe((id) {
      if (!mounted || _disposed) return;
      setState(
        () => _items.removeWhere(
          (item) => item.kind == _ItemKind.a2ui && item.surface?.id == id,
        ),
      );
    });
  }

  /// A2UI surfaces are scoped to one session; a new workspace must not inherit
  /// surface ids from the previous conversation.
  void _resetA2ui() {
    _surfaceCreatedSub?.unsubscribe();
    _surfaceDeletedSub?.unsubscribe();
    _surfaceCreatedSub = null;
    _surfaceDeletedSub = null;
    _a2ui.dispose();
    _initA2ui();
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

  Future<void> _connect({WorkspaceSelection? selection}) async {
    final epoch = ++_connectEpoch;
    setState(() {
      _connecting = true;
      _slowStart = false;
      _error = null;
      _authRejected = false;
    });
    try {
      final spec = widget.app.acp;
      final bridge = BridgeAgent.forTransport(spec?.transport);
      final isStep = bridge?.usesStepProtocol == true;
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
            _workspaceIndex = index;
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
          _workspaceIndex = index;
          if (index != null && index.workspaces.isNotEmpty) {
            final picked = await showWorkspacePicker(
              context,
              index: index,
              activeCwd: _workspaceSelection?.cwd,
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

      final AgentSession session;
      final factory = AcpMiniAppPage.debugSessionFactory;
      if (isStep) {
        // StepCode connects every MCP server in its config before it answers
        // `initialize`, so one that cannot start shows up only as a long wait.
        _slowStartTimer?.cancel();
        _slowStartTimer = Timer(_slowStartAfter, () {
          if (!mounted || epoch != _connectEpoch) return;
          setState(() => _slowStart = true);
        });
      }
      try {
        if (factory != null) {
          session = await factory(widget.app, stepTarget);
        } else if (isStep) {
          session = await StepSession.connect(widget.app, target: stepTarget);
        } else {
          session = await AcpSession.connect(
            widget.app,
            target: stepTarget,
            preferLocal: true,
          );
        }
      } finally {
        _slowStartTimer?.cancel();
        _slowStartTimer = null;
      }
      if (!mounted || epoch != _connectEpoch) {
        await session.dispose();
        return;
      }
      _session = session;
      _workspaceSelection = stepSelection;
      setState(() {
        _connecting = false;
        _slowStart = false;
      });
      _subscription = session.events.listen(_onEvent);
      if (session case final StepSession step) {
        // What StepCode reported while it was starting arrived before there
        // was anything to listen.
        for (final event in step.takeEarlyEvents()) {
          _onEvent(event);
        }
      }
      final sessionId = session.sessionId;
      if (sessionId != null) _onEvent(AcpConnected(sessionId));
      if (session is StepSession && stepSelection?.sessionId != null) {
        await session.loadHistory();
        if (!mounted || epoch != _connectEpoch) return;
      }
      final initialPrompt = widget.initialPrompt;
      if (initialPrompt != null && initialPrompt.isNotEmpty) {
        _input.text = initialPrompt;
        unawaited(_send());
      }
    } on Object catch (error) {
      if (!mounted || epoch != _connectEpoch) return;
      final rejected = BridgeCredentials.isAuthFailure(error);
      setState(() {
        _connecting = false;
        _authRejected = rejected;
        _error = rejected
            ? AppStrings.current.t('acp.errorBridgeToken')
            : TransportSecurity.redactText(error.toString());
      });
    }
  }

  /// Starts over after a failed connection: the transcript and every derived
  /// list belong to the attempt that failed.
  Future<void> _retry() async {
    _resetA2ui();
    _subagents.clear();
    _focusedSubagentId = null;
    unawaited(LiveActivityService.clearApproval());
    setState(() {
      _error = null;
      _items.clear();
      _omittedItems = 0;
      _workspaceFileCache.clear();
      _invalidateWorkspace();
    });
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

  Future<void> _disposeSession() async {
    _connectEpoch += 1;
    await _subscription?.cancel();
    _subscription = null;
    final session = _session;
    _session = null;
    await session?.dispose();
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
      _workspaceIndex = index;
      final selection = await showWorkspacePicker(
        context,
        index: index,
        activeCwd: _workspaceSelection?.cwd,
      );
      if (selection == null || !mounted) return;
      await _openSelection(selection);
    } finally {
      _pickingWorkspace = false;
    }
  }

  /// Switches to a workspace/task from the wide sidebar.
  Future<void> _openSelection(WorkspaceSelection selection) async {
    if (_switchingTask) return;
    final current = _workspaceSelection;
    if (current != null &&
        current.cwd == selection.cwd &&
        current.sessionId == selection.sessionId &&
        _session != null) {
      return;
    }
    _switchingTask = true;
    try {
      await _disposeSession();
      if (!mounted) return;
      _invalidateWorkspace();
      _resetA2ui();
      unawaited(LiveActivityService.clearApproval());
      setState(() {
        _items.clear();
        _omittedItems = 0;
        _subagents.clear();
        _focusedSubagentId = null;
        _usage = null;
        _turnInput = 0;
        _turnOutput = 0;
        _turnTotal = 0;
        _turnCachedRead = 0;
        _turnCachedWrite = 0;
        _turnThought = 0;
        _busy = false;
        _streaming = false;
        _pendingApprovalIds.clear();
        _error = null;
        _workspaceFileCache.clear();
      });
      await _connect(selection: selection);
    } finally {
      _switchingTask = false;
    }
  }

  void _onEvent(AcpEvent event) {
    if (!mounted || _disposed) return;
    if (event is AcpTextChunk) {
      _queueText(event.text, thought: false);
      return;
    }
    if (event is AcpThoughtChunk) {
      _queueText(event.text, thought: true);
      return;
    }
    // Preserve ordering: anything non-textual is a barrier for buffered deltas.
    _flushPendingText();
    if (event is AcpConnected) {
      setState(() {
        _items.add(
          _ChatItem.system(
            AppStrings.current.t(
              'acp.connectedSystem',
              args: {'agent': widget.app.name, 'session': event.sessionId},
            ),
          ),
        );
      });
    } else if (event is AcpDisconnected) {
      final session = _session;
      _session = null;
      unawaited(_subscription?.cancel());
      _subscription = null;
      unawaited(session?.dispose());
      unawaited(LiveActivityService.clearApproval());
      setState(() {
        _busy = false;
        _streaming = false;
        _pendingApprovalIds.clear();
        _items.add(
          _ChatItem.system(AppStrings.current.t('acp.disconnectedSystem')),
        );
      });
    } else if (event is AcpUserText) {
      setState(() {
        _items.add(_ChatItem.user(event.text));
        _streaming = false;
      });
    } else if (event is AcpToolCall) {
      _invalidateWorkspace();
      _subagents.apply(event);
      setState(() {
        final index = _items.indexWhere(
          (item) =>
              item.kind == _ItemKind.tool && item.toolId == event.toolCallId,
        );
        if (index >= 0) {
          final item = _items[index];
          if (!event.partial) {
            item.title = event.title;
            item.status = event.status;
            item.toolKind = event.kind;
            item.rawInput = event.rawInput;
            item.rawOutput = event.rawOutput;
            item.diffs = event.diffs;
            item.toolTexts = event.texts;
            item.images = event.images;
            item.resources = event.resources;
          } else {
            // ToolCallUpdate carries only the fields the agent supplied;
            // never erase accumulated diffs/input on a status-only update.
            if (event.title.isNotEmpty) item.title = event.title;
            if (event.status.isNotEmpty) item.status = event.status;
            if (event.kind != null) item.toolKind = event.kind;
            if (event.rawInput != null) item.rawInput = event.rawInput;
            if (event.rawOutput != null) item.rawOutput = event.rawOutput;
            if (event.contentProvided) {
              item.diffs = event.diffs;
              item.toolTexts = event.texts;
              item.images = event.images;
              item.resources = event.resources;
            }
          }
        } else {
          _items.add(_ChatItem.tool(event));
        }
        _streaming = false;
      });
    } else if (event is AcpPlan) {
      _invalidateWorkspace();
      setState(() {
        final index = _items.lastIndexWhere(
          (item) => item.kind == _ItemKind.plan,
        );
        if (index >= 0) {
          _items[index].plan = event.entries;
        } else {
          _items.add(_ChatItem.plan(event.entries));
        }
        _streaming = false;
      });
    } else if (event is AcpA2ui) {
      setState(() => _streaming = false);
      try {
        _a2ui.processMessages(event.messages);
      } on Object catch (error) {
        setState(
          () => _items.add(
            _ChatItem.error(
              AppStrings.current.t('acp.a2uiFailed', args: {'error': error}),
            ),
          ),
        );
      }
    } else if (event is AcpPermissionRequest) {
      _pendingApprovalIds.add(event.id);
      setState(() {
        _items.add(_ChatItem.permission(event));
        _streaming = false;
      });
      unawaited(_syncApprovalActivity());
    } else if (event is AcpImage) {
      setState(() {
        _items.add(_ChatItem.image(event));
        _streaming = false;
      });
    } else if (event is AcpResource) {
      setState(() {
        _items.add(_ChatItem.resource(event));
        _streaming = false;
      });
    } else if (event is AcpNotice) {
      setState(() => _items.add(_ChatItem.notice(event.message)));
    } else if (event is AcpUsage) {
      setState(() => _usage = event);
      if (_demoUsagePending) {
        _demoUsagePending = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openUsage();
        });
      }
      return;
    } else if (event is AcpTurnUsage) {
      setState(() {
        _turnInput += event.inputTokens;
        _turnOutput += event.outputTokens;
        _turnTotal += event.totalTokens;
        _turnCachedRead += event.cachedReadTokens ?? 0;
        _turnCachedWrite += event.cachedWriteTokens ?? 0;
        _turnThought += event.thoughtTokens ?? 0;
      });
      return;
    } else if (event is AcpTurnEnd) {
      setState(() {
        _busy = false;
        _streaming = false;
      });
    } else if (event is AcpFailure) {
      _pendingApprovalIds.clear();
      unawaited(LiveActivityService.clearApproval());
      setState(() {
        _items.add(_ChatItem.error(event.message));
        _busy = false;
        _streaming = false;
      });
    }
    setState(_trimTranscript);
    _scrollToBottom();
  }

  /// Keeps the transcript within its item and text budgets.
  ///
  /// Whole turns go first, oldest first, so the conversation never starts in
  /// the middle of an exchange; one notice counts what was left out. A turn
  /// that is over the budget on its own is cut at its start instead, short of
  /// any request that still waits for the user.
  void _trimTranscript() {
    final notice =
        _omittedItems > 0 &&
        _items.isNotEmpty &&
        _items.first.kind == _ItemKind.system;
    var start = notice ? 1 : 0;
    var over =
        _items.length - start > _maxTranscriptItems ||
        _charsFrom(start) > _maxTranscriptChars;
    if (!over) return;
    var omitted = 0;
    while (over) {
      final nextTurn = _items.indexWhere(
        (item) => item.kind == _ItemKind.user,
        start + 1,
      );
      // Nothing after the last turn: it has to stay, cut if need be.
      if (nextTurn < 0) break;
      omitted += nextTurn - start;
      start = nextTurn;
      over =
          _items.length - start > _maxTranscriptItems ||
          _charsFrom(start) > _maxTranscriptChars;
    }
    if (over) {
      final guard = _items.indexWhere(
        (item) => item.kind == _ItemKind.permission,
        start,
      );
      final limit = guard < 0 ? _items.length : guard;
      var chars = _charsFrom(start);
      var cut = start;
      while (cut < limit &&
          (_items.length - cut > _maxTranscriptItems ||
              chars > _maxTranscriptChars)) {
        chars -= _itemChars(_items[cut]);
        cut++;
      }
      omitted += cut - start;
      start = cut;
    }
    if (omitted == 0) return;
    _items.removeRange(notice ? 1 : 0, start);
    _omittedItems += omitted;
    final text = AppStrings.current.t(
      'acp.transcriptTrimmed',
      args: {'count': _omittedItems},
    );
    if (notice) {
      _items.first.text = text;
    } else {
      _items.insert(0, _ChatItem.system(text));
    }
    // The workspace lists are derived from the transcript.
    _invalidateWorkspace();
  }

  int _charsFrom(int start) {
    var chars = 0;
    for (var i = start; i < _items.length; i++) {
      chars += _itemChars(_items[i]);
    }
    return chars;
  }

  /// Text one item holds; binary payloads and image data are not counted.
  static int _itemChars(_ChatItem item) {
    var chars = item.text.length + (item.title?.length ?? 0);
    for (final text in item.toolTexts) {
      chars += text.length;
    }
    for (final diff in item.diffs) {
      chars += (diff.oldText?.length ?? 0) + diff.newText.length;
    }
    if (item.rawInput case final String input) chars += input.length;
    if (item.rawOutput case final String output) chars += output.length;
    return chars;
  }

  /// Streams arrive as many small deltas. Appending and rebuilding per token
  /// makes a long response O(n^2) and drops frames; coalesce into one build
  /// per animation frame-ish window instead.
  void _queueText(String text, {required bool thought}) {
    if (_disposed || text.isEmpty) return;
    _pendingChunks.add((thought: thought, text: text));
    if (_textFlushScheduled) return;
    _textFlushScheduled = true;
    _textFlushTimer = Timer(
      const Duration(milliseconds: 32),
      _flushPendingText,
    );
  }

  void _flushPendingText() {
    if (_textFlushTimer != null) {
      _textFlushTimer!.cancel();
      _textFlushTimer = null;
    }
    _textFlushScheduled = false;
    if (_disposed || _pendingChunks.isEmpty) return;
    final chunks = List<({bool thought, String text})>.of(_pendingChunks);
    _pendingChunks.clear();
    if (!mounted) return;
    setState(() {
      for (final chunk in chunks) {
        if (chunk.thought) {
          if (_items.isNotEmpty && _items.last.kind == _ItemKind.thought) {
            _items.last.text += chunk.text;
          } else {
            _items.add(_ChatItem.thought(chunk.text));
          }
          continue;
        }
        if (_streaming &&
            _items.isNotEmpty &&
            _items.last.kind == _ItemKind.agent) {
          _items.last.text += chunk.text;
        } else {
          _items.add(_ChatItem.agent(chunk.text));
          _streaming = true;
        }
      }
      _trimTranscript();
    });
    _scrollToBottom();
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    final session = _session;
    if (text.isEmpty || session == null || _busy) return;

    unawaited(Haptics.tap());
    setState(() {
      _items.add(_ChatItem.user(text));
      _input.clear();
      _busy = true;
      _streaming = false;
    });
    _scrollToBottom(force: true);

    try {
      await session.sendPrompt(text);
    } on Object catch (error) {
      if (!mounted || !identical(_session, session)) return;
      setState(() {
        _items.add(_ChatItem.error(_sendErrorText(error)));
        _busy = false;
      });
    }
  }

  String _sendErrorText(Object error) {
    final text = error is RequestError ? error.message : error.toString();
    final isDsh = widget.app.acp?.transport == AcpTransportKind.dsh;
    if (isDsh &&
        (text.contains('no API key') || text.contains('DEEPSEEK_API_KEY'))) {
      return AppStrings.current.t('acp.errorDshCredentials');
    }
    return AppStrings.current.t('acp.sendFailed', args: {'error': text});
  }

  Future<void> _stop() async {
    unawaited(Haptics.warn());
    await _session?.cancel();
  }

  Future<void> _respondPermission(
    _ChatItem item,
    AcpPermissionOption option,
  ) async {
    final request = item.permission;
    if (request == null ||
        item.resolvedOption != null ||
        item.resolvingPermission) {
      return;
    }
    item.resolvingPermission = true;
    unawaited(Haptics.success());
    try {
      await _session?.respondPermission(request.id, option.id);
      _pendingApprovalIds.remove(request.id);
      if (!mounted) return;
      setState(() => item.resolvedOption = option.name);
      unawaited(_syncApprovalActivity());
    } finally {
      item.resolvingPermission = false;
    }
  }

  Future<void> _cancelPermission(_ChatItem item) async {
    final request = item.permission;
    if (request == null ||
        item.resolvedOption != null ||
        item.resolvingPermission) {
      return;
    }
    item.resolvingPermission = true;
    unawaited(Haptics.tap());
    try {
      await _session?.cancelPermission(request.id);
      _pendingApprovalIds.remove(request.id);
      if (!mounted) return;
      setState(
        () => item.resolvedOption = AppStrings.current.t('acp.cancelled'),
      );
      unawaited(_syncApprovalActivity());
    } finally {
      item.resolvingPermission = false;
    }
  }

  Future<void> _syncApprovalActivity() async {
    if (_pendingApprovalIds.isEmpty) {
      await LiveActivityService.clearApproval();
      return;
    }
    final strings = AppStrings.current;
    final count = _pendingApprovalIds.length;
    await LiveActivityService.showApproval(
      session: widget.app.name,
      title: strings.t('liveActivity.title'),
      // Tool titles can contain commands or prompt text; keep the lock screen
      // generic and only show the pending count.
      tool: strings.t('acp.tool'),
      detail: count == 1
          ? strings.t('liveActivity.detailOne')
          : strings.t('liveActivity.detailMany', args: {'count': count}),
      count: count,
    );
  }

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
    _disposed = true;
    _connectEpoch += 1;
    _textFlushTimer?.cancel();
    _textFlushTimer = null;
    _slowStartTimer?.cancel();
    _slowStartTimer = null;
    _pendingChunks.clear();
    _pendingApprovalIds.clear();
    unawaited(LiveActivityService.clearApproval());
    unawaited(_disposeSession());
    _surfaceCreatedSub?.unsubscribe();
    _surfaceDeletedSub?.unsubscribe();
    _a2ui.dispose();
    _input.dispose();
    _scroll.dispose();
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
              final snapshot = _workspaceSnapshot();
              final operations = _workspaceOperations();
              final canExpandSidebar = constraints.maxWidth >= 1040;
              final autoExpanded = constraints.maxWidth >= 1180;
              final sidebarExpanded =
                  canExpandSidebar &&
                  (_sidebarExpandedOverride ?? autoExpanded);
              final panelWidth = (constraints.maxWidth * 0.36)
                  .clamp(300.0, 500.0)
                  .toDouble();
              final current = _workspaceSelection;
              return Row(
                children: [
                  AgentSidebar(
                    agentName: widget.app.name,
                    accentHex: widget.app.accentHex,
                    connected: _session != null,
                    expanded: sidebarExpanded,
                    canExpand: canExpandSidebar,
                    index: _workspaceIndex,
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
                      subagents: _subagents.items,
                      focusedSubagentId: _focusedSubagentId,
                      focusRevision: _subagentFocusRevision,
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

  void _invalidateWorkspace() {
    _workspaceRevision++;
  }

  /// Dev-only fixture for layout screenshots (`--dart-define=DEMO_SUBAGENTS`).
  void _seedDemoSubagents() {
    _subagents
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
    final usage = _usage;
    if (usage == null) return;
    unawaited(
      showUsageSheet(
        context,
        contextUsed: usage.used,
        contextSize: usage.size,
        inputTokens: _turnInput,
        outputTokens: _turnOutput,
        totalTokens: _turnTotal,
        cachedReadTokens: _turnCachedRead,
        cachedWriteTokens: _turnCachedWrite,
        thoughtTokens: _turnThought,
      ),
    );
  }

  void _openSubagent(SubagentInfo subagent, bool wide) {
    if (wide) {
      // The right pane already owns the detail view; focus its card instead
      // of opening a second overlay.
      _focusSubagent(subagent.id);
      return;
    }
    unawaited(showSubagentDetails(context, subagent));
  }

  /// Opens the subagents the rail folded into its "+N" chip: wide layouts
  /// list them all in the workspace pane, so the first one left out is
  /// focused there; phones get a list of their own.
  void _openAllSubagents(bool wide) {
    final items = _subagents.items;
    if (items.isEmpty) return;
    if (wide) {
      _focusSubagent(items.length > 3 ? items[3].id : items.last.id);
      return;
    }
    unawaited(showSubagentList(context, items));
  }

  /// Points the workspace pane at one subagent.
  void _focusSubagent(String id) {
    setState(() {
      _focusedSubagentId = id;
      _subagentFocusRevision++;
    });
  }

  /// Tool calls, newest first, capped so the pane stays cheap to rebuild.
  List<WorkspaceOperation> _workspaceOperations() {
    if (_operationsCachedRevision == _workspaceRevision) {
      return _operationsCache;
    }
    final operations = <WorkspaceOperation>[];
    for (final item in _items.reversed) {
      if (item.kind != _ItemKind.tool) continue;
      if (item.toolId != null && _subagents.contains(item.toolId!)) continue;
      final title = item.title?.trim();
      if (title == null || title.isEmpty) continue;
      operations.add(
        WorkspaceOperation(
          title: title,
          status: item.status ?? 'completed',
          kind: item.toolKind,
        ),
      );
      if (operations.length >= 100) break;
    }
    _operationsCache = operations;
    _operationsCachedRevision = _workspaceRevision;
    return operations;
  }

  ({List<WorkspaceFileChange> files, List<AcpPlanEntry> plan})
  _workspaceSnapshot() {
    if (_workspaceCachedRevision == _workspaceRevision) {
      return (files: _workspaceFilesCache, plan: _workspacePlanCache);
    }
    final files = <String, WorkspaceFileChange>{};
    var plan = const <AcpPlanEntry>[];
    for (final item in _items) {
      if (item.kind == _ItemKind.plan) {
        plan = item.plan;
      }
      if (item.kind != _ItemKind.tool) continue;
      for (final diff in item.diffs) {
        if ((diff.oldText ?? '') == diff.newText) continue;
        final cached = _workspaceFileCache[diff.path];
        if (cached != null && identical(cached.diff, diff)) {
          files[diff.path] = cached.change;
          continue;
        }
        final change = WorkspaceFileChange(
          path: diff.path,
          oldText: diff.oldText,
          newText: diff.newText,
        );
        _workspaceFileCache[diff.path] = (diff: diff, change: change);
        files[diff.path] = change;
      }
    }
    while (_workspaceFileCache.length > 500) {
      final oldest = _workspaceFileCache.keys.first;
      _workspaceFileCache.remove(oldest);
    }
    _workspaceCachedRevision = _workspaceRevision;
    _workspaceFilesCache = files.values.toList(growable: false);
    _workspacePlanCache = plan;
    return (files: _workspaceFilesCache, plan: _workspacePlanCache);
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
        _workspaceSelection != null) {
      final selection = _workspaceSelection!;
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
    final connected = _session != null;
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
                    if (_usage != null)
                      Tooltip(
                        message: AppStrings.current.t('usage.title'),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(99),
                          onTap: _openUsage,
                          child: StatusPill(
                            label:
                                '${AppStrings.current.t('usage.remaining')} '
                                '${formatTokenCount((_usage!.size - _usage!.used).clamp(0, _usage!.size))}',
                            color:
                                _usage!.size > 0 &&
                                    _usage!.used / _usage!.size > 0.8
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
          if (BridgeAgent.forTransport(spec?.transport) != null && !_connecting)
            IconOrb(
              icon: Icons.folder_open_rounded,
              onPressed: _switchWorkspace,
              tooltip: AppStrings.current.t('workspace.chooseWorkspace'),
            ),
          if (_busy)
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
    if (_connecting) {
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
              if (_slowStart) ...[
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
    if (_error != null) {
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
                  Text(_error!, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  if (_authRejected) ...[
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
        ? _items.where((item) => item.kind != _ItemKind.plan).toList()
        : _items;
    final hasContent = visible.any((item) => item.kind != _ItemKind.system);
    final plan = _workspaceSnapshot().plan;
    final subagents = _subagents.items;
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
                    enabled: _session != null,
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
                        _session != null &&
                        !_busy &&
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
