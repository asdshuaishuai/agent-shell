import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import 'acp_session.dart';
import 'bridge_credentials.dart';
import 'transport_security.dart';

/// Client for StepCode's `step --sdk-stdio` protocol, exposed by the
/// `agent-shell-remote` StepCode extension.
///
/// Frames are JSON objects:
/// `{protocol, version, kind: request|response|event, id, method, payload}`.
class StepSession implements AgentSession {
  StepSession._(this._socket);

  static const _protocolName = 'step-agent-sdk';
  static const _protocolVersion = 1;
  static const _timeout = Duration(seconds: 20);

  /// The SDK host binds MCP servers before it reads stdin; a slow or broken
  /// MCP server can delay the initialize response by 30s or more.
  static const _connectTimeout = Duration(seconds: 75);

  /// The SDK host's bridge refuses frames past 8 MiB, so anything larger has
  /// already been mangled on the way here.
  static const _maxFrameChars = 16 * 1024 * 1024;

  /// How hard the host thinks, by the token budget that asks for each: it
  /// names the level by the size of the budget it is given.
  static const _thinkingTokens = <String, int>{
    'off': 0,
    'minimal': 1999,
    'low': 7999,
    'medium': 19999,
    'high': 49999,
    'xhigh': 50000,
  };

  /// Left to the host, which has a default of its own and one per model.
  static const _thinkingDefault = 'default';

  /// What the host does before a tool changes anything, as it names them.
  static const _permissionModes = [
    'default',
    'acceptEdits',
    'plan',
    'bypassPermissions',
    'dontAsk',
  ];

  /// Asks for every tool, the way the app has from the start.
  static const _permissionAsk = 'default';

  final WebSocket _socket;
  final StreamController<AcpEvent> _events =
      StreamController<AcpEvent>.broadcast();

  /// What StepCode reported before anything listened to [events].
  final EarlyEvents _early = EarlyEvents();

  final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  final Map<String, String> _toolTitles = {};

  /// Requests put to the user, oldest first, that the user has not answered.
  final List<String> _openPermissions = [];

  /// The models the host can run on, as it listed them.
  List<AcpSettingOption> _models = const [];

  /// What is in effect: what the host last said, or what the user chose.
  String? _model;
  String _thinking = _thinkingDefault;
  String _permission = _permissionAsk;
  AcpSettings? _settings;

  /// The settings the user chose while nothing ran: they go with the next
  /// prompt, since the host only changes them for a turn in flight.
  Set<String> _pendingSettings = {};

  /// The host is saying what is in effect, for a query that runs nothing (see
  /// [_announce]). What it says until that ends is no turn of the user's.
  bool _announcing = false;
  Timer? _announceTimer;

  /// While the host is asked what is in effect: a prompt waits for it, since
  /// the host serves one query at a time.
  Future<void>? _announceDone;

  /// The settings the host is being asked to change right now.
  final Set<String> _changing = {};
  StreamSubscription<dynamic>? _subscription;

  /// Opens the socket for [connect]; a test supplies its own other end.
  @visibleForTesting
  static Future<WebSocket> Function(String url, Map<String, String> headers)?
  debugSocketFactory;

  String? _sessionId;
  String? _queryId;
  bool _initialized = false;
  bool _disposed = false;
  bool _socketClosed = false;
  bool _connectedEmitted = false;
  bool _turnHadContent = false;
  int _lastUsedTokens = 0;
  int? _lastContextWindow;
  String _lastError = '';
  int _nextId = 0;

  @override
  Stream<AcpEvent> get events => _events.stream;

  @override
  String? get sessionId => _sessionId;

  @override
  bool get isConnected => _initialized && !_disposed;

  @override
  String get diagnostic => TransportSecurity.redactText(_lastError);

  @override
  AcpSettings? get settings => _settings;

  /// Notices StepCode sent while it was starting, oldest first, such as an MCP
  /// server that could not start. They arrived before [events] had a
  /// listener, so the first listener takes them here.
  List<AcpEvent> takeEarlyEvents() => _early.take();

  static Future<StepSession> connect(MiniApp app, {String? target}) async {
    final spec = app.acp;
    if (spec == null || spec.transport != AcpTransportKind.step) {
      throw AcpException(AppStrings.current.t('acp.errorMissingConfig'));
    }
    final url = target ?? spec.target;
    // The bridge token rides in a header, never in the saved URL.
    final headers = await BridgeCredentials.headersFor(url, bridge: true);
    final socket =
        await (debugSocketFactory?.call(url, headers) ??
                WebSocket.connect(url, headers: headers))
            .timeout(_timeout);
    final session = StepSession._(socket);
    try {
      await session._initialize();
      return session;
    } on Object {
      await session.dispose();
      rethrow;
    }
  }

  Future<void> _initialize() async {
    _subscription = _socket.listen(
      _onFrame,
      onError: (Object error) {
        _socketClosed = true;
        _fail('Step connection error: $error');
      },
      onDone: () {
        _socketClosed = true;
        _fail('Step connection closed');
      },
      cancelOnError: false,
    );
    final response = await _sendRequest('initialize', {
      'protocolRange': {'min': 1, 'max': 1},
    }, timeout: _connectTimeout);
    if (response['error'] != null) {
      throw AcpException(_errorMessage(response));
    }
    _initialized = true;
    _saySettings();
    unawaited(_loadModels());
    unawaited(_announceDone = _announce());
  }

  /// Has the host say which model is in effect, without a turn: a query
  /// started without a prompt opens as any turn does, saying so, and ends at
  /// once. Without it the model stays unsaid until the first prompt.
  Future<void> _announce() async {
    // Said from now on: the answer opens the query, and what ends it comes
    // before anything else of the host's can.
    _announcing = true;
    _announceTimer = Timer(const Duration(seconds: 5), _endAnnouncement);
    try {
      final response = await _sendRequest(
        'query.start',
        const {
          'prompt': '',
          'options': {'hasPermissionCallback': true},
        },
        sessionId: _sessionId,
        timeout: const Duration(seconds: 5),
      );
      if (response['error'] != null) {
        _endAnnouncement();
        return;
      }
      final sessionId = _record(response['payload'])['sessionId']?.toString();
      if (sessionId != null && sessionId.isNotEmpty) _sessionId = sessionId;
    } on Object {
      // Unsaid: which model is in effect waits for the first turn.
      _endAnnouncement();
    }
  }

  void _endAnnouncement() {
    _announceTimer?.cancel();
    _announceTimer = null;
    _announcing = false;
  }

  /// Asks which models the host can run on. It is a convenience: without the
  /// list there is still the model in effect, only nothing to change it to.
  Future<void> _loadModels() async {
    try {
      final response = await _sendRequest(
        'runtime.supported_models',
        const {},
        timeout: const Duration(seconds: 5),
      );
      if (_disposed || response['error'] != null) return;
      // The list is the answer itself: the host wraps it in nothing.
      final listed = response['payload'];
      if (listed is! List) return;
      if (listed.isEmpty) return; // Said already: there is none to choose.
      _models = List.unmodifiable([
        for (final raw in listed)
          if (raw is Map && raw['id'] is String)
            AcpSettingOption(
              value: raw['id'] as String,
              name: raw['displayName'] as String? ?? raw['id'] as String,
            ),
      ]);
      _saySettings();
    } on Object {
      // Nothing to choose from; the one in effect is still said.
    }
  }

  /// Says what is in effect, to whoever listens, and keeps it for whoever
  /// listens later.
  void _saySettings() {
    final settings = _settings = AcpSettings([
      AcpSetting(
        id: AcpSettingIds.model,
        name: 'Model',
        options: _models,
        value: _model,
        pending: _pendingSettings.contains(AcpSettingIds.model),
        changing: _changing.contains(AcpSettingIds.model),
      ),
      AcpSetting(
        id: AcpSettingIds.thinking,
        name: 'Thinking',
        options: [
          for (final level in [_thinkingDefault, ..._thinkingTokens.keys])
            AcpSettingOption(value: level, name: level),
        ],
        value: _thinking,
        pending: _pendingSettings.contains(AcpSettingIds.thinking),
        changing: _changing.contains(AcpSettingIds.thinking),
      ),
      AcpSetting(
        id: AcpSettingIds.permission,
        name: 'Permission',
        options: [
          for (final mode in _permissionModes)
            AcpSettingOption(value: mode, name: mode),
        ],
        value: _permission,
        pending: _pendingSettings.contains(AcpSettingIds.permission),
        changing: _changing.contains(AcpSettingIds.permission),
      ),
    ]);
    if (!_disposed) _events.add(settings);
  }

  /// Takes [settings] back as what is in effect, after the host would not
  /// change it.
  void _takeBack(AcpSettings settings) {
    _model = settings[AcpSettingIds.model]?.value;
    _thinking = settings[AcpSettingIds.thinking]?.value ?? _thinkingDefault;
    _permission = settings[AcpSettingIds.permission]?.value ?? _permissionAsk;
    _pendingSettings = {
      for (final choice in settings.choices)
        if (choice.pending) choice.id,
    };
  }

  /// Replays the persisted turns of a resumed StepCode task. Call this after
  /// subscribing to [events]; history is best effort and never fails the live
  /// session.
  Future<void> loadHistory({
    int limit = 500,
    void Function(AcpEvent)? onEvent,
  }) async {
    if (_disposed) return;
    try {
      final response = await _sendRequest('session.messages', {'limit': limit});
      if (response['error'] != null) return;
      final payload = _record(response['payload']);
      final messages = payload['messages'];
      if (messages is! List) return;
      for (final raw in messages) {
        if (raw is! Map) continue;
        _emitHistory(_record(raw), onEvent);
      }
    } on Object {
      // History is optional; a live session still works without it.
    }
  }

  void _emitHistory(
    Map<String, dynamic> entry,
    void Function(AcpEvent)? onEvent,
  ) {
    void emit(AcpEvent event) {
      if (onEvent != null) {
        onEvent(event);
      } else {
        _events.add(event);
      }
    }

    final type = entry['type'];
    final body = _record(entry['message']);
    final content = body['content'];
    if (type == 'user') {
      if (content is String) {
        if (content.trim().isNotEmpty) emit(AcpUserText(content));
        return;
      }
      if (content is! List) return;
      for (final raw in content) {
        if (raw is! Map) continue;
        final block = _record(raw);
        if (block['type'] == 'text') {
          final text = block['text']?.toString() ?? '';
          if (text.trim().isNotEmpty) emit(AcpUserText(text));
        } else if (block['type'] == 'tool_result') {
          final toolId = block['tool_use_id']?.toString();
          if (toolId == null) continue;
          final isError = block['is_error'] == true;
          emit(
            AcpToolCall(
              toolCallId: toolId,
              title: _toolTitles[toolId] ?? 'Tool',
              status: isError ? 'failed' : 'completed',
              rawOutput: block['content'],
            ),
          );
        }
      }
      return;
    }
    if (type != 'assistant') return;
    if (content is String) {
      if (content.trim().isNotEmpty) emit(AcpTextChunk(content));
      return;
    }
    if (content is! List) return;
    for (final raw in content) {
      if (raw is! Map) continue;
      final block = _record(raw);
      switch (block['type']) {
        case 'text':
          final text = block['text']?.toString() ?? '';
          if (text.trim().isNotEmpty) emit(AcpTextChunk(text));
        case 'thinking':
        case 'reasoning':
          final text = block['text']?.toString() ?? '';
          if (text.trim().isNotEmpty) emit(AcpThoughtChunk(text));
        case 'tool_use':
          final id = block['id']?.toString();
          if (id == null) continue;
          final title = block['name']?.toString() ?? 'Tool';
          _toolTitles[id] = title;
          emit(
            AcpToolCall(
              toolCallId: id,
              title: title,
              status: 'completed',
              rawInput: block['input'],
            ),
          );
      }
    }
  }

  Future<Map<String, dynamic>> _sendRequest(
    String method,
    Map<String, dynamic> payload, {
    String? sessionId,
    Duration? timeout,
  }) {
    if (_disposed || _socketClosed) {
      return Future<Map<String, dynamic>>.error(
        AcpException(AppStrings.current.t('acp.errorNotConnected')),
      );
    }
    final id = 'req_${++_nextId}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    _write({
      'protocol': _protocolName,
      'version': _protocolVersion,
      'kind': 'request',
      'id': id,
      'method': method,
      'sessionId': ?sessionId,
      'payload': payload,
    });
    return completer.future.timeout(
      timeout ?? _timeout,
      onTimeout: () {
        _pending.remove(id);
        throw AcpException(
          AppStrings.current.t('acp.sendFailed', args: {'error': method}),
        );
      },
    );
  }

  void _write(Map<String, dynamic> frame) {
    if (_disposed || _socketClosed) return;
    try {
      _socket.add(jsonEncode(frame));
    } on StateError {
      _socketClosed = true;
      _fail(AppStrings.current.t('acp.errorNotConnected'));
    }
  }

  void _respond(
    String replyTo, {
    Map<String, dynamic>? payload,
    Map<String, dynamic>? error,
  }) {
    _write({
      'protocol': _protocolName,
      'version': _protocolVersion,
      'kind': 'response',
      'id': 'res_${++_nextId}',
      'replyTo': replyTo,
      'payload': ?payload,
      'error': ?error,
    });
  }

  void _onFrame(dynamic data) {
    if (data is! String) return;
    if (data.length > _maxFrameChars) {
      // The transport has no size negotiation. Dropping the frame and reading
      // on would leave the current turn waiting for a reply that never comes,
      // so end the session with a visible error instead, as the ACP path
      // does for an oversized message.
      _fail(AppStrings.current.t('acp.errorFrameTooLarge'));
      unawaited(dispose());
      return;
    }
    Map<String, dynamic> frame;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map) return;
      frame = decoded.cast<String, dynamic>();
    } on FormatException {
      return;
    }

    if (frame['kind'] == 'response') {
      final replyTo = frame['replyTo'];
      if (replyTo is String) {
        _pending.remove(replyTo)?.complete(frame);
      }
      return;
    }
    if (frame['kind'] == 'request') {
      _onRequest(frame);
      return;
    }
    if (frame['kind'] == 'event') {
      _onEvent(frame);
    }
  }

  void _onRequest(Map<String, dynamic> frame) {
    final id = frame['id'];
    if (id is! String) return;
    final method = frame['method'];
    if (method == 'permission.request') {
      final payload = _record(frame['payload']);
      final toolName = payload['toolName']?.toString() ?? 'Tool';
      final frameId = id;
      _openPermissions.add(frameId);
      _events.add(
        AcpPermissionRequest(
          id: frameId,
          toolName: toolName,
          // StepCode's host only asks; the two answers are this client's.
          options: [
            AcpPermissionOption(
              id: 'allow',
              name: AppStrings.current.t('acp.allow'),
              kind: 'allow_once',
            ),
            AcpPermissionOption(
              id: 'deny',
              name: AppStrings.current.t('acp.deny'),
              kind: 'reject_once',
            ),
          ],
        ),
      );
      return;
    }
    // SDK tools and hooks are not registered by this client.
    _respond(
      id,
      error: {
        'code': 'UNSUPPORTED',
        'message': 'Step $method is not supported',
      },
    );
  }

  void _onEvent(Map<String, dynamic> frame) {
    final method = frame['method'];
    final payload = _record(frame['payload']);
    switch (method) {
      case 'query.message':
        _onMessage(_record(payload['message']));
      case 'user_notification':
        final message = payload['message']?.toString();
        if (message != null && message.isNotEmpty) {
          _lastError = message;
          _early.deliver(AcpNotice(message), _events);
        }
      case 'extension_error':
        _fail(payload['message']?.toString() ?? 'Step extension error');
    }
  }

  void _onMessage(Map<String, dynamic> message) {
    final type = message['type'];
    if (type == 'custom' && message['customType'] == 'step.usage_provenance') {
      final data = _record(message['data']);
      final window = (data['contextWindow'] as num?)?.toInt();
      if (window != null && window > 0) {
        _lastContextWindow = window;
        if (_lastUsedTokens > 0) {
          _events.add(AcpUsage(used: _lastUsedTokens, size: window));
        }
      }
      return;
    }
    if (type == 'system') {
      final sessionId = message['session_id']?.toString();
      if (sessionId != null && sessionId.isNotEmpty) _sessionId = sessionId;
      if (!_connectedEmitted && sessionId != null) {
        _connectedEmitted = true;
        _events.add(AcpConnected(sessionId));
      }
      // What a turn starts on is what is in effect.
      if (message['subtype'] == 'init') {
        final model = message['model'];
        if (_announcing) {
          // Of a query that runs nothing the model is only heard: one waiting
          // for the next turn goes on waiting, and nothing else is taken.
          if (model is String &&
              model.isNotEmpty &&
              model != _model &&
              !_pendingSettings.contains(AcpSettingIds.model)) {
            _model = model;
            _saySettings();
          }
          return;
        }
        if (model is String && model.isNotEmpty) _model = model;
        final mode = message['permissionMode'];
        if (mode is String && _permissionModes.contains(mode)) {
          _permission = mode;
        }
        // The turn took what was chosen for it; it is in effect now.
        _pendingSettings.clear();
        _saySettings();
      }
      return;
    }
    if (type == 'assistant') {
      final body = _record(message['message']);
      final content = body['content'];
      if (content is String) {
        if (content.isNotEmpty) {
          _events.add(AcpTextChunk(content));
        }
      } else if (content is List) {
        for (final block in content) {
          _onContentBlock(_record(block));
        }
      }
      final usage = _record(body['usage']);
      if (usage.isNotEmpty) {
        final input = (usage['input'] as num?)?.toInt() ?? 0;
        final output = (usage['output'] as num?)?.toInt() ?? 0;
        final total = (usage['totalTokens'] as num?)?.toInt() ?? input + output;
        if (total > 0) {
          _lastUsedTokens = total;
          final window = _lastContextWindow;
          if (window != null && window > 0) {
            _events.add(AcpUsage(used: total, size: window));
          }
          _events.add(
            AcpTurnUsage(
              inputTokens: input,
              outputTokens: output,
              totalTokens: total,
              cachedReadTokens: (usage['cacheRead'] as num?)?.toInt(),
              cachedWriteTokens: (usage['cacheWrite'] as num?)?.toInt(),
              thoughtTokens: (usage['reasoning'] as num?)?.toInt(),
            ),
          );
        }
      }
      return;
    }
    if (type == 'user') {
      final body = _record(message['message']);
      final content = body['content'];
      if (content is List) {
        for (final block in content) {
          final item = _record(block);
          if (item['type'] != 'tool_result') continue;
          final toolId = item['tool_use_id']?.toString();
          if (toolId == null) continue;
          final isError = item['is_error'] == true;
          _events.add(
            AcpToolCall(
              toolCallId: toolId,
              title: _toolTitles[toolId] ?? 'Tool',
              status: isError ? 'failed' : 'completed',
              rawOutput: item['content'],
            ),
          );
        }
      }
      return;
    }
    if (type == 'result') {
      if (_announcing) {
        // The query that ran nothing is over. No turn of the user's ended,
        // and nothing was left unsaid.
        _endAnnouncement();
        return;
      }
      _queryId = null;
      _openPermissions.clear();
      if (!_turnHadContent) {
        _events.add(AcpNotice(AppStrings.current.t('acp.emptyReply')));
      }
      _events.add(const AcpTurnEnd());
      return;
    }
    if (type == 'status') {
      if (message['status'] == 'error') {
        _fail(message['detail']?.toString() ?? 'Step turn failed');
      }
      return;
    }
    if (type == 'permission_denied') {
      _events.add(
        AcpTextChunk(message['message']?.toString() ?? 'Permission denied'),
      );
      // The host gives a request up after a minute. It says so here, without
      // naming the request: the one still open that nobody answered is it.
      if (_openPermissions.isNotEmpty) {
        _events.add(AcpPermissionClosed(_openPermissions.removeAt(0)));
      }
    }
  }

  void _onContentBlock(Map<String, dynamic> block) {
    switch (block['type']) {
      case 'text':
        final text = block['text']?.toString() ?? '';
        if (text.isEmpty) return;
        _turnHadContent = true;
        _events.add(AcpTextChunk(text));
      case 'thinking':
      case 'reasoning':
        final text = block['text']?.toString() ?? '';
        if (text.isNotEmpty) {
          _turnHadContent = true;
          _events.add(AcpThoughtChunk(text));
        }
      case 'tool_use':
        final id = block['id']?.toString();
        if (id == null) return;
        final title = block['name']?.toString() ?? 'Tool';
        _toolTitles[id] = title;
        _turnHadContent = true;
        _events.add(
          AcpToolCall(
            toolCallId: id,
            title: title,
            status: 'inProgress',
            rawInput: block['input'],
          ),
        );
    }
  }

  @override
  Future<void> sendPrompt(String text) async {
    if (!_initialized || _disposed) {
      throw AcpException(AppStrings.current.t('acp.errorNotConnected'));
    }
    await _announceDone;
    if (_disposed) {
      throw AcpException(AppStrings.current.t('acp.errorNotConnected'));
    }
    _lastError = '';
    _turnHadContent = false;
    final response = await _sendRequest('query.start', {
      'prompt': text,
      // The host asks before a tool that changes anything, but only of a
      // client that says it will answer. Told nothing, it blocks the tool
      // with "no interactive permission callback is available".
      'options': {
        'permissionMode': _permission,
        'hasPermissionCallback': true,
        // What the user chose while nothing ran goes with the next turn.
        'model': ?_model,
        'maxThinkingTokens': ?_thinkingTokens[_thinking],
      },
    }, sessionId: _sessionId);
    if (response['error'] != null) {
      throw AcpException(_errorMessage(response));
    }
    final payload = _record(response['payload']);
    _queryId = payload['queryId']?.toString();
    final sessionId = payload['sessionId']?.toString();
    if (sessionId != null && sessionId.isNotEmpty) {
      _sessionId = sessionId;
    }
  }

  @override
  Future<void> cancel() async {
    final queryId = _queryId;
    if (queryId == null) return;
    try {
      await _sendRequest('query.interrupt', {
        'queryId': queryId,
      }, sessionId: _sessionId);
    } on Object {
      // The turn may already have settled.
    }
  }

  @override
  Future<void> setSetting(String id, String value) async {
    if (!_initialized || _disposed) {
      throw AcpException(AppStrings.current.t('acp.errorNotConnected'));
    }
    if (!_offered(id, value)) {
      throw AcpException(AppStrings.current.t('workbench.settingNotOffered'));
    }
    final before = _settings;
    switch (id) {
      case AcpSettingIds.model:
        _model = value;
      case AcpSettingIds.thinking:
        _thinking = value;
      case AcpSettingIds.permission:
        _permission = value;
    }
    // The next prompt carries it whatever the host says now.
    if (id != AcpSettingIds.thinking || value != _thinkingDefault) {
      _pendingSettings.add(id);
    } else {
      _pendingSettings.remove(id);
    }
    // The host changes these for a turn in flight only; with nothing running
    // there is nobody to ask.
    if (_queryId == null) {
      _saySettings();
      return;
    }
    // Told at once, the change reaches the turn's next call.
    _changing.add(id);
    _saySettings();
    try {
      final response = await _sendRequest(
        _setMethodOf(id),
        _setPayloadOf(id, value),
        sessionId: _sessionId,
        timeout: const Duration(seconds: 10),
      );
      if (response['error'] != null) {
        // The turn ended in the moment between, and its word is still on the
        // way: nobody was there to ask, so it goes with the next turn.
        if (_record(response['error'])['code'] == 'SESSION_NOT_FOUND') {
          _queryId = null;
          return;
        }
        if (before != null) _takeBack(before);
        throw AcpException(_errorMessage(response));
      }
      // What the host applied stands, and is in effect from now on.
      final answer = _record(response['payload']);
      final applied = switch (id) {
        AcpSettingIds.model => answer['model'],
        AcpSettingIds.thinking => answer['level'],
        _ => answer['permissionMode'],
      };
      if (applied is String && applied.isNotEmpty && _offered(id, applied)) {
        switch (id) {
          case AcpSettingIds.model:
            _model = applied;
          case AcpSettingIds.thinking:
            _thinking = applied;
          case AcpSettingIds.permission:
            _permission = applied;
        }
      }
      _pendingSettings.remove(id);
    } on Object {
      if (before != null) _takeBack(before);
      rethrow;
    } finally {
      _changing.remove(id);
      _saySettings();
    }
  }

  /// Whether this session has a setting [id] that can be [value].
  bool _offered(String id, String value) => switch (id) {
    AcpSettingIds.model =>
      _models.isEmpty || _models.any((option) => option.value == value),
    AcpSettingIds.thinking =>
      value == _thinkingDefault || _thinkingTokens.containsKey(value),
    AcpSettingIds.permission => _permissionModes.contains(value),
    _ => false,
  };

  static String _setMethodOf(String id) => switch (id) {
    AcpSettingIds.model => 'query.set_model',
    AcpSettingIds.thinking => 'query.set_max_thinking_tokens',
    _ => 'query.set_permission_mode',
  };

  Map<String, dynamic> _setPayloadOf(String id, String value) => switch (id) {
    AcpSettingIds.model => {'model': value},
    AcpSettingIds.thinking => {'tokens': _thinkingTokens[value] ?? 0},
    _ => {'mode': value},
  };

  @override
  Future<void> respondPermission(String requestId, String optionId) async {
    _openPermissions.remove(requestId);
    _respond(
      requestId,
      payload: {
        'behavior': optionId == 'allow' ? 'allow' : 'deny',
        if (optionId != 'allow') 'message': 'Denied by the user',
      },
    );
  }

  @override
  Future<void> cancelPermission(String requestId) async {
    _openPermissions.remove(requestId);
    _respond(
      requestId,
      payload: {'behavior': 'deny', 'message': 'Cancelled by the user'},
    );
  }

  void _fail(String message) {
    _lastError = message;
    _endAnnouncement();
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(AcpException(message));
      }
    }
    _pending.clear();
    if (!_disposed) _events.add(AcpFailure(message));
  }

  static String _errorMessage(Map<String, dynamic> response) {
    final error = _record(response['error']);
    return error['message']?.toString() ?? 'Step protocol error';
  }

  static Map<String, dynamic> _record(Object? value) {
    if (value is Map) return value.cast<String, dynamic>();
    return const {};
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _announceTimer?.cancel();
    await _subscription?.cancel();
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(
          AcpException(AppStrings.current.t('acp.errorNotConnected')),
        );
      }
    }
    _pending.clear();
    await _socket.close();
    await _events.close();
  }
}
