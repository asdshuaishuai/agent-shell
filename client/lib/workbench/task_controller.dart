import 'dart:async';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:acp_dart/acp_dart.dart' show RequestError;
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:flutter/foundation.dart';

import '../a2ui/agent_catalog.dart';
import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import '../models/workspace_selection.dart';
import '../services/acp_session.dart';
import '../services/agent_settings_store.dart';
import '../services/agent_workspaces.dart';
import '../services/bridge_agents.dart';
import '../services/bridge_credentials.dart';
import '../services/step_session.dart';
import '../services/subagent_tracker.dart';
import '../services/transport_security.dart';
import '../ui/haptics.dart';
import 'chat_item.dart';
import 'workspace_change.dart';

/// Opens the session of a task for [app], on [target] when the caller picked a
/// specific workspace.
typedef AgentSessionFactory = Future<AgentSession> Function(
  MiniApp app,
  String? target,
);

/// One task: a conversation with an agent in one workspace.
///
/// Owns the session, the transcript and what the transcript implies (changed
/// files, plan, subagents, operation log). It never touches a
/// [BuildContext]: views read it, call its methods and rebuild on
/// [notifyListeners], which is also how a shell learns that a task which is
/// not on screen is streaming or waiting for the user.
class TaskController extends ChangeNotifier {
  TaskController({
    required this.app,
    this.sessionFactory,
    this.slowStartAfter = slowStartDefault,
    AgentSettingsStore? settingsStore,
  }) : settingsStore = settingsStore ?? AgentSettingsStore.inMemory();

  final MiniApp app;

  /// Opens real sessions while null, see `WorkbenchPage.debugSessionFactory`.
  final AgentSessionFactory? sessionFactory;

  /// What the user chose for this agent before, so the task starts there.
  final AgentSettingsStore settingsStore;

  /// A StepCode start is called slow once it has outlasted this. StepCode
  /// connects every MCP server in its config before it answers `initialize`,
  /// so one that cannot start shows up only as a long wait.
  static const slowStartDefault = Duration(seconds: 8);
  final Duration slowStartAfter;

  /// Asked to keep the newest entry in view; what "bottom" is belongs to the
  /// view. [force] follows even when the user scrolled up to read.
  void Function({bool force})? onScrollToBottom;

  /// Told when the requests waiting for the user change, so what the system
  /// shows outside the app can count every task's; see [TaskRegistry].
  void Function()? onApprovalsChanged;

  /// Entries the transcript may hold.
  static const maxTranscriptItems = 500;

  /// Text the transcript may hold in total, in characters. Past it whole
  /// turns are left out, oldest first, and a notice says how many.
  static const maxTranscriptChars = 400000;

  final List<ChatItem> _items = [];
  int _transcriptChars = 0;
  final SubagentTracker _subagents = SubagentTracker();

  /// Changes to the derived workspace view: plan, changed files and tool
  /// operations. Text streaming does not bump this, so panels can listen here
  /// without rebuilding for every token.
  final ValueNotifier<int> workspaceChanges = ValueNotifier(0);

  final Set<String> _pendingApprovalIds = {};
  final List<({bool thought, String text})> _pendingChunks = [];
  int _pendingTextChars = 0;
  final Map<String, ({AcpDiff diff, WorkspaceFileChange change})>
  _workspaceFileCache = {};
  late MessageProcessor<ComponentImplementation> _a2ui = _createA2ui();
  Subscription? _surfaceCreatedSub;
  Subscription? _surfaceDeletedSub;
  AgentSession? _session;
  StreamSubscription<AcpEvent>? _subscription;
  WorkspaceSelection? _selection;
  String? _requestedSessionId;
  AgentWorkspaceIndex? _workspaceIndex;
  Timer? _textFlushTimer;
  Timer? _slowStartTimer;
  String? _focusedSubagentId;

  /// Bumped with every focus request, so focusing the same subagent twice is
  /// still a change for whoever shows it.
  int _focusRevision = 0;

  /// Entries left out by [_trimTranscript] since the transcript was last
  /// cleared. While this is above zero the first entry is the notice.
  int _omittedItems = 0;
  int _connectEpoch = 0;
  int _workspaceRevision = 0;
  int _workspaceCachedRevision = -1;
  int _operationsCachedRevision = -1;
  List<WorkspaceFileChange> _workspaceFilesCache = const [];
  List<AcpPlanEntry> _workspacePlanCache = const [];
  List<WorkspaceOperation> _operationsCache = const [];
  AcpUsage? _usage;
  AcpSettings? _settings;

  /// The choices remembered for this agent that were already asked of the
  /// session, or found not to be on offer.
  final Set<String> _replayed = {};
  int _turnInput = 0;
  int _turnOutput = 0;
  int _turnTotal = 0;
  int _turnCachedRead = 0;
  int _turnCachedWrite = 0;
  int _turnThought = 0;
  String? _error;
  bool _closed = false;
  bool _connecting = true;
  bool _loadingHistory = false;
  bool _slowStart = false;
  bool _busy = false;
  bool _streaming = false;
  bool _opening = false;
  bool _textFlushScheduled = false;
  bool _suspended = false;

  /// The bridge answered 401/403: the token is missing or no longer valid,
  /// which the user can fix in place instead of re-adding the app.
  bool _authRejected = false;

  /// The transcript, oldest first. Read only: it changes through events.
  List<ChatItem> get items => _items;

  AgentSession? get session => _session;

  bool get connecting => _connecting;

  /// Earlier messages are being loaded after resuming a persisted session.
  bool get loadingHistory => _loadingHistory;

  bool get slowStart => _slowStart;

  /// Why there is no session, shown in place of the transcript.
  String? get error => _error;

  bool get authRejected => _authRejected;

  /// The workspace and task this conversation lives in, when the agent has
  /// such a thing.
  WorkspaceSelection? get selection => _selection;

  /// Every workspace and task the agent knows about, as far as this task has
  /// looked. Null when the agent has none or could not be asked.
  AgentWorkspaceIndex? get workspaceIndex => _workspaceIndex;
  set workspaceIndex(AgentWorkspaceIndex? value) {
    if (identical(value, _workspaceIndex)) return;
    _workspaceIndex = value;
    notifyListeners();
  }

  /// Entries [items] no longer starts with, see [maxTranscriptItems].
  int get omittedItems => _omittedItems;

  bool get busy => _busy;

  bool get streaming => _streaming;

  bool get canSend => _session != null && !_busy && !_closed;

  /// No session although the task has one: it gave way to another task of the
  /// same agent (see [TaskRegistry]). The conversation stays as it was.
  bool get suspended => _suspended;

  /// Whether [suspend] may take the session: a task that is running a turn
  /// or waiting for the user keeps it.
  bool get canSuspend =>
      _session != null && !_busy && !_connecting && _pendingApprovalIds.isEmpty;

  /// Requests that wait for the user, by id.
  Set<String> get pendingApprovals => _pendingApprovalIds;

  SubagentTracker get subagents => _subagents;

  String? get focusedSubagentId => _focusedSubagentId;

  int get focusRevision => _focusRevision;

  AcpUsage? get usage => _usage;

  /// What the agent lets the user choose for this session, as it last said.
  /// Null until the agent has said anything; it stays after the session is
  /// gone, as the conversation does.
  AcpSettings? get settings => _settings;

  /// The model in effect, as the agent writes it; null while the agent has
  /// not said, or has no choice to make.
  String? get model => _settings?[AcpSettingIds.model]?.value;
  int get turnInput => _turnInput;
  int get turnOutput => _turnOutput;
  int get turnTotal => _turnTotal;
  int get turnCachedRead => _turnCachedRead;
  int get turnCachedWrite => _turnCachedWrite;
  int get turnThought => _turnThought;

  /// The changed files and the latest plan the transcript implies. Derived
  /// once per change, not once per build.
  ({List<WorkspaceFileChange> files, List<AcpPlanEntry> plan})
  get workspaceSnapshot {
    if (_workspaceCachedRevision == _workspaceRevision) {
      return (files: _workspaceFilesCache, plan: _workspacePlanCache);
    }
    final files = <String, WorkspaceFileChange>{};
    var plan = const <AcpPlanEntry>[];
    for (final item in _items) {
      if (item.kind == ChatItemKind.plan) plan = item.plan;
      if (item.kind != ChatItemKind.tool) continue;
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
      _workspaceFileCache.remove(_workspaceFileCache.keys.first);
    }
    _workspaceCachedRevision = _workspaceRevision;
    _workspaceFilesCache = files.values.toList(growable: false);
    _workspacePlanCache = plan;
    return (files: _workspaceFilesCache, plan: _workspacePlanCache);
  }

  /// Tool calls, newest first, capped so the list stays cheap to rebuild.
  /// Subagent calls are left out: they have their own list.
  List<WorkspaceOperation> get operations {
    if (_operationsCachedRevision == _workspaceRevision) {
      return _operationsCache;
    }
    final operations = <WorkspaceOperation>[];
    for (final item in _items.reversed) {
      if (item.kind != ChatItemKind.tool) continue;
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

  // ---------------------------------------------------------------------------
  // Connecting

  /// Back to "connecting" before a new attempt: whatever went wrong before is
  /// no longer what the user should see.
  void resetConnection() {
    if (_closed) return;
    _connecting = true;
    _loadingHistory = false;
    _slowStart = false;
    _error = null;
    _authRejected = false;
    notifyListeners();
  }

  /// Starts the session for [selection], on [target]. Without a selection
  /// the agent decides where the task lives. A failure leaves it in [error]
  /// rather than throwing, so every caller ends in the same place.
  ///
  /// [replayHistory] is off for a task that comes back after a [suspend]: its
  /// conversation is still here, reading it again would double it.
  Future<void> connect({
    WorkspaceSelection? selection,
    String? target,
    bool replayHistory = true,
  }) async {
    final epoch = ++_connectEpoch;
    resetConnection();
    _requestedSessionId = selection?.sessionId;
    try {
      final spec = app.acp;
      final isStep =
          BridgeAgent.forTransport(spec?.transport)?.usesStepProtocol == true;
      if (isStep) {
        _slowStartTimer?.cancel();
        _slowStartTimer = Timer(slowStartAfter, () {
          if (_closed || epoch != _connectEpoch) return;
          _slowStart = true;
          notifyListeners();
        });
      }
      final AgentSession session;
      try {
        final factory = sessionFactory;
        if (factory != null) {
          session = await factory(app, target);
        } else if (isStep) {
          session = await StepSession.connect(app, target: target);
        } else {
          session = await AcpSession.connect(
            app,
            target: target,
            preferLocal: true,
          );
        }
      } finally {
        _slowStartTimer?.cancel();
        _slowStartTimer = null;
      }
      if (_closed || epoch != _connectEpoch) {
        // Superseded on the way: a newer attempt owns the task now.
        await session.dispose();
        return;
      }
      _session = session;
      _selection = selection;
      _suspended = false;
      _connecting = false;
      _slowStart = false;
      notifyListeners();
      _adoptSessionId(session.sessionId);
      _subscription = session.events.listen(_onEvent);
      final early = switch (session) {
        final StepSession step => step.takeEarlyEvents(),
        final AcpSession acp => acp.takeEarlyEvents(),
        _ => const <AcpEvent>[],
      };
      // Settings, connection state and resumed history can all arrive while
      // the session is still opening, before this controller subscribes.
      for (final event in early) {
        _onEvent(event);
      }
      final sessionId = session.sessionId;
      if (sessionId != null && !early.any((event) => event is AcpConnected)) {
        _onEvent(AcpConnected(sessionId));
      }
      // What the agent offers, then what the user chose for it before.
      _adoptSettings(session.settings);
      if (replayHistory &&
          session is StepSession &&
          selection?.sessionId != null) {
        _loadingHistory = true;
        notifyListeners();
        try {
          await session.loadHistory(onEvent: _onEvent);
        } finally {
          _loadingHistory = false;
          if (!_closed && epoch == _connectEpoch) notifyListeners();
        }
        // History text uses the same delta buffer as live text. Flush it
        // before the caller can send a new turn, otherwise the new user
        // message can overtake the replayed agent reply.
        _flushPendingText();
        _streaming = false;
        if (_closed || epoch != _connectEpoch) return;
      }
    } on Object catch (error) {
      failConnecting(error, epoch: epoch);
    }
  }

  /// Ends an attempt with [error] in place of the transcript. An attempt that
  /// was superseded on the way leaves the state to the newer one.
  void failConnecting(Object error, {int? epoch}) {
    if (_closed || (epoch != null && epoch != _connectEpoch)) return;
    final rejected = BridgeCredentials.isAuthFailure(error);
    _connecting = false;
    _authRejected = rejected;
    _error = rejected
        ? AppStrings.current.t('acp.errorBridgeToken')
        : TransportSecurity.redactText(error.toString());
    notifyListeners();
  }

  /// Switches to another workspace or task: everything on screen belongs to
  /// the task that was open, so it all goes before the new session starts.
  Future<void> open(WorkspaceSelection selection) async {
    final current = _selection;
    if (current != null &&
        current.cwd == selection.cwd &&
        current.sessionId == selection.sessionId &&
        _session != null) {
      return;
    }
    final spec = app.acp;
    if (spec == null || _opening) return;
    _opening = true;
    try {
      await _disposeSession();
      _invalidateWorkspace();
      _resetA2ui();
      _approvalsChanged();
      _items.clear();
      _transcriptChars = 0;
      _omittedItems = 0;
      _subagents.clear();
      _focusedSubagentId = null;
      _usage = null;
      _settings = null;
      _replayed.clear();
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
      _suspended = false;
      _workspaceFileCache.clear();
      notifyListeners();
      await connect(
        selection: selection,
        target: AgentWorkspaceClient.withSelection(
          spec.target,
          cwd: selection.cwd,
          sessionId: selection.sessionId,
        ),
      );
    } finally {
      _opening = false;
    }
  }

  /// Gives up the session but keeps the conversation, so another task of the
  /// same agent can use it. Only a task that is [canSuspend] is asked to.
  Future<void> suspend() async {
    if (_session == null) return;
    _adoptSessionId(_session?.sessionId);
    await _disposeSession();
    _suspended = true;
    _busy = false;
    _streaming = false;
    _connecting = false;
    _slowStart = false;
    _error = null;
    _authRejected = false;
    notifyListeners();
  }

  /// Brings back the session a [suspend] gave up.
  Future<void> resume() async {
    if (_closed || _session != null || !_suspended) return;
    final selection = _selection;
    if (selection == null || selection.sessionId == null) {
      // The task never got an id from the agent: it comes back as a new one.
      _suspended = false;
      return;
    }
    await connect(
      selection: selection,
      target: _targetFor(selection),
      replayHistory: false,
    );
  }

  /// The bridge URL of [selection], for agents served by a bridge.
  String? _targetFor(WorkspaceSelection selection) {
    final spec = app.acp;
    if (spec == null || BridgeAgent.forTransport(spec.transport) == null) {
      return null;
    }
    return AgentWorkspaceClient.withSelection(
      spec.target,
      cwd: selection.cwd,
      sessionId: selection.sessionId,
    );
  }

  /// The agent's own id of the task, once it told us: it is what a resume
  /// needs, and a new task only learns it with its first turn.
  void _adoptSessionId(String? sessionId) {
    final selection = _selection;
    if (sessionId == null ||
        sessionId.isEmpty ||
        selection == null ||
        selection.sessionId != null) {
      return;
    }
    _selection = WorkspaceSelection(
      cwd: selection.cwd,
      workspaceName: selection.workspaceName,
      sessionId: sessionId,
      taskTitle: selection.taskTitle,
    );
    notifyListeners();
  }

  /// Throws away the conversation that failed to connect and starts over.
  void resetForRetry() {
    _resetA2ui();
    _subagents.clear();
    _focusedSubagentId = null;
    _approvalsChanged();
    _error = null;
    _items.clear();
    _transcriptChars = 0;
    _omittedItems = 0;
    _workspaceFileCache.clear();
    _invalidateWorkspace();
    notifyListeners();
  }

  /// Starts the task over after it failed to connect, where it was. Returns
  /// false when there is nowhere to go back to, because the task never
  /// learned where it lives: the caller then has to find out again.
  Future<bool> retry() async {
    final selection = _selection;
    if (selection == null || _closed) return false;
    resetForRetry();
    await connect(selection: selection, target: _targetFor(selection));
    return true;
  }

  // ---------------------------------------------------------------------------
  // Talking to the agent

  /// Sends [text] as the user's next message. Returns once the agent has
  /// taken it; the reply arrives through [items].
  Future<void> send(String text) async {
    final session = _session;
    text = text.trim();
    if (text.isEmpty || session == null || _busy || _closed) return;
    _adoptSessionId(session.sessionId);

    unawaited(Haptics.tap());
    _changed(() {
      _items.add(ChatItem.user(text));
      _busy = true;
      _streaming = false;
    });
    _scrollToBottom(force: true);

    try {
      await session.sendPrompt(text);
    } on Object catch (error) {
      if (_closed || !identical(_session, session)) return;
      _changed(() {
        _items.add(ChatItem.error(_sendErrorText(error)));
        _busy = false;
      });
    }
  }

  String _sendErrorText(Object error) {
    final text = error is RequestError ? error.message : error.toString();
    final isDsh = app.acp?.transport == AcpTransportKind.dsh;
    if (isDsh &&
        (text.contains('no API key') || text.contains('DEEPSEEK_API_KEY'))) {
      return AppStrings.current.t('acp.errorDshCredentials');
    }
    return AppStrings.current.t('acp.sendFailed', args: {'error': text});
  }

  /// Asks the agent to stop what it is doing.
  Future<void> stop() async {
    unawaited(Haptics.warn());
    await _session?.cancel();
  }

  /// Answers a request in [item] with [option].
  Future<void> respondPermission(
    ChatItem item,
    AcpPermissionOption option,
  ) async {
    final request = item.permission;
    if (request == null ||
        item.resolvedOption != null ||
        item.permissionClosed ||
        item.resolvingPermission) {
      return;
    }
    item.resolvingPermission = true;
    item.touch();
    unawaited(Haptics.success());
    try {
      await _session?.respondPermission(request.id, option.id);
      _pendingApprovalIds.remove(request.id);
      if (_closed) return;
      _changed(() {
        item.resolvedOption = option.name;
        item.touch();
      });
      _approvalsChanged();
    } finally {
      item.resolvingPermission = false;
      item.touch();
    }
  }

  /// Ends the requests that still wait for the user: the one called [id], or
  /// every one once the turn is over or the session is gone.
  ///
  /// The agent let them go, so there is nothing left to answer. Kept as
  /// waiting, a request would offer its buttons for good and hold the task as
  /// one that cannot be set aside.
  void _closePermissions({String? id}) {
    for (final item in _items) {
      final request = item.permission;
      if (request == null ||
          item.resolvedOption != null ||
          item.permissionClosed ||
          !_pendingApprovalIds.contains(request.id) ||
          (id != null && request.id != id)) {
        continue;
      }
      item.permissionClosed = true;
      item.touch();
    }
    if (id == null) {
      _pendingApprovalIds.clear();
    } else {
      _pendingApprovalIds.remove(id);
    }
  }

  /// Declines a request in [item] on the user's behalf.
  Future<void> cancelPermission(ChatItem item) async {
    final request = item.permission;
    if (request == null ||
        item.resolvedOption != null ||
        item.permissionClosed ||
        item.resolvingPermission) {
      return;
    }
    item.resolvingPermission = true;
    item.touch();
    unawaited(Haptics.tap());
    try {
      await _session?.cancelPermission(request.id);
      _pendingApprovalIds.remove(request.id);
      if (_closed) return;
      _changed(() {
        item.resolvedOption = AppStrings.current.t('acp.cancelled');
        item.touch();
      });
      _approvalsChanged();
    } finally {
      item.resolvingPermission = false;
      item.touch();
    }
  }

  /// Points whatever shows subagent details at one of them.
  void focusSubagent(String id) {
    _focusedSubagentId = id;
    _focusRevision++;
    _invalidateWorkspace();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Settings

  /// Asks the agent to set [id] to [value]: which model to run on, how hard to
  /// think, what to ask about, or whatever else it offers. A choice made while
  /// nothing runs goes with the next turn. It is kept as what the user wants
  /// for this agent, so its next task starts there.
  ///
  /// Returns false when there is no one to ask or the agent would not, which
  /// is said in the conversation; nothing changes then.
  Future<bool> setSetting(String id, String value) =>
      _setSetting(id, value, remember: true);

  Future<bool> _setSetting(
    String id,
    String value, {
    required bool remember,
  }) async {
    final session = _session;
    if (session == null || _closed) return false;
    if (_settings?[id] != null) {
      _settings = _settings!.changing(id, true);
      notifyListeners();
    }
    try {
      await session.setSetting(id, value);
    } on Object catch (error) {
      if (_closed) return false;
      final reason = error is AcpException
          ? error.message
          : TransportSecurity.redactText(error.toString());
      _changed(
        () => _items.add(
          ChatItem.notice(
            AppStrings.current.t(
              'workbench.settingFailed',
              args: {'setting': _settingName(id), 'error': reason},
            ),
          ),
        ),
      );
      return false;
    } finally {
      if (identical(_session, session)) {
        // The session says what is in effect; it may have said it already.
        _settings = session.settings ?? _settings?.changing(id, false);
        notifyListeners();
      }
    }
    if (remember) settingsStore.remember(app.id, id, value);
    return true;
  }

  /// What to call the setting [id] in what the user reads: the well-known
  /// ones are the app's to name, the rest are named as the agent named them.
  String _settingName(String id) => switch (id) {
    AcpSettingIds.model => AppStrings.current.t('workbench.settingModel'),
    AcpSettingIds.thinking => AppStrings.current.t('workbench.settingThinking'),
    AcpSettingIds.permission => AppStrings.current.t(
      'workbench.settingPermission',
    ),
    AcpSettingIds.mode => AppStrings.current.t('workbench.settingMode'),
    _ => _settings?[id]?.name ?? id,
  };

  /// Takes [settings] as what the agent offers, then asks for the choices the
  /// user made for this agent before, for as long as it still offers them.
  void _adoptSettings(AcpSettings? settings) {
    if (settings == null) return;
    _settings = settings;
    _replayRemembered();
    notifyListeners();
  }

  /// A choice from before waits until the agent says it is on offer, which
  /// may be after the session started: it is asked for then, once. One the
  /// agent no longer offers is left alone, and not asked for again.
  void _replayRemembered() {
    final settings = _settings;
    if (settings == null || _session == null) return;
    for (final choice in settingsStore.choicesFor(app.id).values.entries) {
      if (_replayed.contains(choice.key)) continue;
      final setting = settings[choice.key];
      if (setting == null || setting.options.isEmpty) continue;
      _replayed.add(choice.key);
      if (setting.value == choice.value) continue;
      if (!setting.options.any((option) => option.value == choice.value)) {
        continue;
      }
      unawaited(_setSetting(choice.key, choice.value, remember: false));
    }
  }

  // ---------------------------------------------------------------------------
  // Events

  void _onEvent(AcpEvent event) {
    if (_closed) return;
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
      final resumed = _requestedSessionId == event.sessionId;
      _changed(() {
        _items.add(
          ChatItem.system(
            resumed
                ? AppStrings.current.t(
                    'acp.resumedSystem',
                    args: {'session': event.sessionId},
                  )
                : AppStrings.current.t(
                    'acp.connectedSystem',
                    args: {'agent': app.name, 'session': event.sessionId},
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
      _changed(() {
        _busy = false;
        _streaming = false;
        _closePermissions();
        _items.add(
          ChatItem.system(AppStrings.current.t('acp.disconnectedSystem')),
        );
      });
      _approvalsChanged();
    } else if (event is AcpUserText) {
      _changed(() {
        _items.add(ChatItem.user(event.text));
        _streaming = false;
      });
    } else if (event is AcpToolCall) {
      _invalidateWorkspace();
      _subagents.apply(event);
      _changed(() {
        final index = _items.indexWhere(
          (item) =>
              item.kind == ChatItemKind.tool && item.toolId == event.toolCallId,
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
          item.touch();
        } else {
          _items.add(ChatItem.tool(event));
        }
        _streaming = false;
      });
    } else if (event is AcpPlan) {
      _invalidateWorkspace();
      _changed(() {
        final index = _items.lastIndexWhere(
          (item) => item.kind == ChatItemKind.plan,
        );
        if (index >= 0) {
          _items[index].plan = event.entries;
          _items[index].touch();
        } else {
          _items.add(ChatItem.plan(event.entries));
        }
        _streaming = false;
      });
    } else if (event is AcpA2ui) {
      _changed(() => _streaming = false);
      try {
        _a2ui.processMessages(event.messages);
      } on Object catch (error) {
        _changed(
          () => _items.add(
            ChatItem.error(
              AppStrings.current.t('acp.a2uiFailed', args: {'error': error}),
            ),
          ),
        );
      }
    } else if (event is AcpPermissionRequest) {
      _pendingApprovalIds.add(event.id);
      _changed(() {
        _items.add(ChatItem.permission(event));
        _streaming = false;
      });
      _approvalsChanged();
    } else if (event is AcpImage) {
      _changed(() {
        _items.add(ChatItem.image(event));
        _streaming = false;
      });
    } else if (event is AcpResource) {
      _changed(() {
        _items.add(ChatItem.resource(event));
        _streaming = false;
      });
    } else if (event is AcpPermissionClosed) {
      _changed(() => _closePermissions(id: event.id));
      _approvalsChanged();
    } else if (event is AcpNotice) {
      _changed(() => _items.add(ChatItem.notice(event.message)));
    } else if (event is AcpUsage) {
      _changed(() => _usage = event);
      return;
    } else if (event is AcpSettings) {
      _settings = event;
      _replayRemembered();
      notifyListeners();
      return;
    } else if (event is AcpTurnUsage) {
      _changed(() {
        _turnInput += event.inputTokens;
        _turnOutput += event.outputTokens;
        _turnTotal += event.totalTokens;
        _turnCachedRead += event.cachedReadTokens ?? 0;
        _turnCachedWrite += event.cachedWriteTokens ?? 0;
        _turnThought += event.thoughtTokens ?? 0;
      });
      return;
    } else if (event is AcpTurnEnd) {
      _changed(() {
        _closePermissions();
        _busy = false;
        _streaming = false;
      });
    } else if (event is AcpFailure) {
      _changed(() {
        _closePermissions();
        _items.add(ChatItem.error(event.message));
        _busy = false;
        _streaming = false;
      });
      _approvalsChanged();
    }
    _trimTranscript();
    notifyListeners();
    _scrollToBottom();
  }

  /// Keeps the transcript within its entry and text budgets.
  ///
  /// Whole turns go first, oldest first, so the conversation never starts in
  /// the middle of an exchange; one notice counts what was left out. A turn
  /// that is over the budget on its own is cut at its start instead, short of
  /// any request that still waits for the user.
  void _trimTranscript() {
    final notice =
        _omittedItems > 0 &&
        _items.isNotEmpty &&
        _items.first.kind == ChatItemKind.system;
    var start = notice ? 1 : 0;
    var chars = _transcriptChars - (notice ? chatItemChars(_items.first) : 0);
    var over =
        _items.length - start > maxTranscriptItems ||
        chars > maxTranscriptChars;
    if (!over) return;
    var omitted = 0;
    while (over) {
      final nextTurn = _items.indexWhere(
        (item) => item.kind == ChatItemKind.user,
        start + 1,
      );
      // Nothing after the last turn: it has to stay, cut if need be.
      if (nextTurn < 0) break;
      chars -= _charsRange(start, nextTurn);
      omitted += nextTurn - start;
      start = nextTurn;
      over =
          _items.length - start > maxTranscriptItems ||
          chars > maxTranscriptChars;
    }
    if (over) {
      final guard = _items.indexWhere(
        (item) => item.kind == ChatItemKind.permission,
        start,
      );
      final limit = guard < 0 ? _items.length : guard;
      var cut = start;
      while (cut < limit &&
          (_items.length - cut > maxTranscriptItems ||
              chars > maxTranscriptChars)) {
        chars -= chatItemChars(_items[cut]);
        cut++;
      }
      omitted += cut - start;
      start = cut;
    }
    if (omitted == 0) return;
    final removeFrom = notice ? 1 : 0;
    _transcriptChars -= _charsRange(removeFrom, start);
    _items.removeRange(removeFrom, start);
    _omittedItems += omitted;
    final text = AppStrings.current.t(
      'acp.transcriptTrimmed',
      args: {'count': _omittedItems},
    );
    if (notice) {
      final before = chatItemChars(_items.first);
      _items.first.text = text;
      _items.first.touch();
      _transcriptChars += chatItemChars(_items.first) - before;
    } else {
      final item = ChatItem.system(text);
      _items.insert(0, item);
      _transcriptChars += chatItemChars(item);
    }
    // The workspace lists are derived from the transcript.
    _invalidateWorkspace();
  }

  int _charsRange(int start, int end) {
    var chars = 0;
    for (var i = start; i < end; i++) {
      chars += chatItemChars(_items[i]);
    }
    return chars;
  }

  void _recountTranscript() {
    var chars = 0;
    for (final item in _items) {
      chars += chatItemChars(item);
    }
    _transcriptChars = chars;
  }

  /// Streams arrive as many small deltas. Appending and rebuilding per token
  /// makes a long response O(n^2) and drops frames; coalesce into one build
  /// per animation frame-ish window instead.
  void _queueText(String text, {required bool thought}) {
    if (_closed || text.isEmpty) return;
    _pendingChunks.add((thought: thought, text: text));
    _pendingTextChars += text.length;
    if (_textFlushScheduled) return;
    _textFlushScheduled = true;
    _textFlushTimer = Timer(
      Duration(milliseconds: _pendingTextChars > 2000 ? 64 : 32),
      _flushPendingText,
    );
  }

  void _flushPendingText() {
    if (_textFlushTimer != null) {
      _textFlushTimer!.cancel();
      _textFlushTimer = null;
    }
    _textFlushScheduled = false;
    if (_closed || _pendingChunks.isEmpty) return;
    final chunks = List<({bool thought, String text})>.of(_pendingChunks);
    _pendingChunks.clear();
    _pendingTextChars = 0;
    _changed(() {
      for (final chunk in chunks) {
        if (chunk.thought) {
          if (_items.isNotEmpty && _items.last.kind == ChatItemKind.thought) {
            _items.last.text += chunk.text;
            _items.last.touch();
            _transcriptChars += chunk.text.length;
          } else {
            final item = ChatItem.thought(chunk.text);
            _items.add(item);
            _transcriptChars += chatItemChars(item);
          }
          continue;
        }
        if (_streaming &&
            _items.isNotEmpty &&
            _items.last.kind == ChatItemKind.agent) {
          _items.last.text += chunk.text;
          _items.last.touch();
          _transcriptChars += chunk.text.length;
        } else {
          final item = ChatItem.agent(chunk.text);
          _items.add(item);
          _transcriptChars += chatItemChars(item);
          _streaming = true;
        }
      }
      _trimTranscript();
    }, recount: false);
    _scrollToBottom();
  }

  /// Applies [change] and tells the listeners, once. Streaming text maintains
  /// the character total itself; other changes recount before trimming.
  void _changed(void Function() change, {bool recount = true}) {
    change();
    if (recount) _recountTranscript();
    notifyListeners();
  }

  void _scrollToBottom({bool force = false}) {
    onScrollToBottom?.call(force: force);
  }

  void _approvalsChanged() {
    onApprovalsChanged?.call();
  }

  void _invalidateWorkspace() {
    _workspaceRevision++;
    workspaceChanges.value++;
  }

  MessageProcessor<ComponentImplementation> _createA2ui() {
    final processor = MessageProcessor<ComponentImplementation>(
      catalogs: [basicCatalog(), agentCatalog()],
    );
    // Surfaces are scoped to one session: a new task must not inherit surface
    // ids from the previous conversation.
    _surfaceCreatedSub = processor.model.onSurfaceCreated.subscribe((surface) {
      if (_closed) return;
      _changed(() => _items.add(ChatItem.a2ui(surface)));
      _scrollToBottom();
    });
    _surfaceDeletedSub = processor.model.onSurfaceDeleted.subscribe((id) {
      if (_closed) return;
      _changed(
        () => _items.removeWhere(
          (item) => item.kind == ChatItemKind.a2ui && item.surface?.id == id,
        ),
      );
    });
    return processor;
  }

  void _resetA2ui() {
    _surfaceCreatedSub?.unsubscribe();
    _surfaceDeletedSub?.unsubscribe();
    _surfaceCreatedSub = null;
    _surfaceDeletedSub = null;
    _a2ui.dispose();
    _a2ui = _createA2ui();
  }

  Future<void> _disposeSession() async {
    _connectEpoch += 1;
    await _subscription?.cancel();
    _subscription = null;
    final session = _session;
    _session = null;
    await session?.dispose();
  }

  /// Ends the task: closes the session and stops listening to anything. Call
  /// once the view is gone; the agent itself keeps whatever it was doing.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _connectEpoch += 1;
    _textFlushTimer?.cancel();
    _textFlushTimer = null;
    _slowStartTimer?.cancel();
    _slowStartTimer = null;
    _pendingChunks.clear();
    _pendingApprovalIds.clear();
    _approvalsChanged();
    final closing = _disposeSession();
    _surfaceCreatedSub?.unsubscribe();
    _surfaceDeletedSub?.unsubscribe();
    _a2ui.dispose();
    await closing;
    workspaceChanges.dispose();
    dispose();
  }
}
