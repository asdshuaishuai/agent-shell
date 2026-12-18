import 'dart:async';
import 'dart:convert';

import 'package:a2ui_core/a2ui_core.dart' show BasicCatalog;
import 'package:acp_dart/acp_dart.dart';

import '../a2ui/agent_catalog.dart';
import '../l10n/app_strings.dart';
import '../models/mini_app.dart';
import 'acp_session.dart';
import 'acp_transport.dart';
import 'acp_v2_events.dart';
import 'transport_security.dart';

/// Thin raw ACP v2 adapter. The typed `acp_dart` client remains the v1 path;
/// this class exists because v2 changes message, prompt and tool semantics
/// enough that reusing the v1 types would lose information.
class AcpV2Session
    implements
        AgentSession,
        AcpIdempotentPromptSession,
        AcpCloseableSession,
        AcpV2ProtocolSession {
  AcpV2Session._(this._events, this._preferDshAccount);

  final StreamController<AcpEvent> _events;
  final bool _preferDshAccount;
  final EarlyEvents _early = EarlyEvents(limit: 1000);
  final Map<String, Completer<Map<String, dynamic>>> _pendingPermissions = {};
  final Set<String> _changing = {};
  int _permissionSeq = 0;
  int _promptSeq = 0;

  AcpTransportHandle? _transportHandle;
  Connection? _connection;
  List<Map<String, dynamic>> _configOptions = const [];
  List<AcpV2AuthMethod> _authMethods = const [];
  Map<String, dynamic> _agentCapabilities = const {};
  AcpSettings? _settings;
  String? _sessionId;
  String _lastStderr = '';
  bool _disposed = false;
  bool _turnActive = false;

  @override
  Stream<AcpEvent> get events => _events.stream;

  List<AcpEvent> takeEarlyEvents() => _early.take();

  @override
  String? get sessionId => _sessionId;

  @override
  bool get isConnected => _sessionId != null && !_disposed;

  @override
  int get acpMajorVersion => 2;

  int get protocolVersion => acpMajorVersion;

  @override
  String get diagnostic => TransportSecurity.redactText(_lastStderr.trim());

  @override
  AcpSettings? get settings => _settings;

  List<AcpV2AuthMethod> get authMethods => List.unmodifiable(_authMethods);

  /// Negotiates v2 and opens a session. Returns null when the agent selects
  /// v1, after closing the probe transport so the caller can reopen v1.
  static Future<AcpV2Session?> tryConnect(
    AcpSpec spec, {
    String? target,
    bool preferDshAccount = false,
    bool replayHistory = true,
    AcpStream Function(AcpSpec spec, String? target)? debugStreamFactory,
  }) async {
    final events = StreamController<AcpEvent>.broadcast();
    final session = AcpV2Session._(events, preferDshAccount);
    try {
      final useV2 = await session._start(
        spec,
        target: target,
        replayHistory: replayHistory,
        debugStreamFactory: debugStreamFactory,
      );
      if (!useV2) await session.dispose();
      return useV2 ? session : null;
    } on Object {
      await session.dispose();
      rethrow;
    }
  }

  void _emit(AcpEvent event) {
    if (_disposed || _events.isClosed) return;
    _early.deliver(event, _events);
  }

  Future<bool> _start(
    AcpSpec spec, {
    required String? target,
    required bool replayHistory,
    AcpStream Function(AcpSpec spec, String? target)? debugStreamFactory,
  }) async {
    final transport = await openAcpTransport(
      spec,
      target,
      standIn: debugStreamFactory,
      onStderr: (chunk) {
        _lastStderr = '$_lastStderr$chunk';
        if (_lastStderr.length > 8000) {
          _lastStderr = _lastStderr.substring(_lastStderr.length - 8000);
        }
      },
    );
    _transportHandle = transport;
    final connection = Connection(
      (method, params) =>
          Future<Object?>.error(RequestError.methodNotFound(method)),
      _onNotification,
      transport.stream,
      requestContextHandler: _onRequest,
    );
    _connection = connection;
    unawaited(connection.closed.then((_) => _onConnectionClosed()));

    final initialized = await connection.sendRequest<Map<String, dynamic>>(
      'initialize',
      {
        'protocolVersion': 2,
        'info': {
          'name': 'agent-shell',
          'title': 'Agent Shell',
          'version': '1.0.0',
        },
        'capabilities': {
          '_meta': {
            'a2ui': {
              'versions': ['1.0'],
              'catalogs': [BasicCatalog.v1_0Id, agentCatalogId],
            },
          },
        },
      },
    );
    final version = initialized['protocolVersion'];
    if (version == 1) return false;
    if (version is! int || version != 2) {
      throw AcpException(AppStrings.current.t('acp.errorUnsupported'));
    }
    _agentCapabilities = _asMap(initialized['capabilities']);
    _authMethods = List.unmodifiable([
      for (final raw in _asMaps(initialized['authMethods']))
        if (raw['methodId'] is String && raw['name'] is String)
          AcpV2AuthMethod(
            methodId: raw['methodId'] as String,
            name: raw['name'] as String,
            type: _asString(raw['type']) ?? 'agent',
            description: _asString(raw['description']),
            raw: raw,
          ),
    ]);

    final uri = Uri.tryParse(target ?? spec.target);
    final resumeId = uri?.queryParameters['session'];
    if (resumeId != null && resumeId.isNotEmpty) {
      _sessionId = resumeId;
      final resumed = await connection.sendRequest<Map<String, dynamic>>(
        'session/resume',
        {
          'sessionId': resumeId,
          'cwd': transport.workspace,
          'mcpServers': const [],
          if (replayHistory) 'replayFrom': {'type': 'start'},
        },
      );
      _adoptConfigOptions(resumed['configOptions']);
    } else {
      final opened = await connection.sendRequest<Map<String, dynamic>>(
        'session/new',
        {'cwd': transport.workspace, 'mcpServers': const []},
      );
      final sessionId = opened['sessionId'];
      if (sessionId is! String || sessionId.isEmpty) {
        throw const FormatException('ACP v2 session/new returned no sessionId');
      }
      _sessionId = sessionId;
      _adoptConfigOptions(opened['configOptions']);
    }
    if (_preferDshAccount) await _preferDshAccountModel();
    _emit(AcpConnected(_sessionId!));
    return true;
  }

  void _onConnectionClosed() {
    if (_disposed) return;
    _sessionId = null;
    _turnActive = false;
    _cancelPermissions();
    _emit(const AcpDisconnected());
  }

  Future<Object?> _onRequest(
    String method,
    dynamic params,
    RequestContext context,
  ) async {
    switch (method) {
      case 'session/request_permission':
        return _requestPermission(params, context);
      case 'elicitation/create':
        return {'action': 'cancel'};
      default:
        throw RequestError.methodNotFound(method);
    }
  }

  Future<void> _onNotification(String method, dynamic params) async {
    if (_disposed) return;
    if (method == 'session/update') {
      _onSessionUpdate(params);
    } else if (method == 'auth/status_update') {
      _emit(AcpAuthStatusUpdate(_asMap(params)));
    }
  }

  Future<Map<String, dynamic>> _requestPermission(
    dynamic params,
    RequestContext context,
  ) async {
    final raw = _asMap(params);
    final options = <AcpPermissionOption>[];
    for (final option in _asMaps(raw['options'])) {
      final id = _asString(option['optionId']);
      final name = _asString(option['name']);
      final kind = _asString(option['kind']);
      if (id == null || name == null || kind == null) continue;
      options.add(AcpPermissionOption(id: id, name: name, kind: kind));
    }
    if (options.isEmpty) {
      return const {
        'outcome': {'outcome': 'cancelled'},
      };
    }

    final id = 'perm-${_permissionSeq++}';
    final completer = Completer<Map<String, dynamic>>();
    _pendingPermissions[id] = completer;
    final title = _asString(raw['title']) ?? AppStrings.current.t('acp.tool');
    final subject = raw['subject'] is Map ? _asMap(raw['subject']) : null;
    final subjectToolCall = subject?['type'] == 'tool_call'
        ? _asMap(subject?['toolCall'])
        : null;
    if (subjectToolCall != null) {
      _onToolCallUpdate(
        _asString(raw['sessionId']) ?? _sessionId ?? '',
        subjectToolCall,
      );
    }
    _emit(
      AcpV2PermissionRequest(
        id: id,
        sessionId: _asString(raw['sessionId']) ?? _sessionId ?? '',
        title: title,
        description: _asString(raw['description']),
        subject: raw['subject'] is Map ? _asMap(raw['subject']) : null,
        options: options,
      ),
    );

    final result = await Future.any<Map<String, dynamic>>([
      completer.future,
      context.cancelled.then<Map<String, dynamic>>(
        (_) => const {
          'outcome': {'outcome': 'cancelled'},
        },
      ),
    ]);
    if (context.isCancelled) {
      _pendingPermissions.remove(id);
      _emit(AcpPermissionClosed(id));
    }
    return result;
  }

  void _cancelPermissions() {
    final pending = List.of(_pendingPermissions.entries);
    _pendingPermissions.clear();
    for (final entry in pending) {
      if (!entry.value.isCompleted) {
        entry.value.complete(const {
          'outcome': {'outcome': 'cancelled'},
        });
      }
      _emit(AcpPermissionClosed(entry.key));
    }
  }

  @override
  Future<void> respondPermission(String requestId, String optionId) async {
    final completer = _pendingPermissions.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    completer.complete({
      'outcome': {'outcome': 'selected', 'optionId': optionId},
    });
  }

  @override
  Future<void> cancelPermission(String requestId) async {
    final completer = _pendingPermissions.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    completer.complete(const {
      'outcome': {'outcome': 'cancelled'},
    });
  }

  @override
  Future<void> sendPrompt(String text, {String? idempotencyKey}) async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null || _disposed) {
      throw StateError(AppStrings.current.t('acp.errorNotConnected'));
    }
    _turnActive = true;
    try {
      final result = await connection.sendRequest<Map<String, dynamic>>(
        'session/prompt',
        {
          'sessionId': sessionId,
          'prompt': [
            {'type': 'text', 'text': text},
          ],
          'idempotencyKey':
              idempotencyKey ??
              'agent-shell-${DateTime.now().microsecondsSinceEpoch}-${_promptSeq++}',
        },
      );
      _emit(AcpPromptAccepted(_asString(result['messageId'])));
    } on Object {
      _turnActive = false;
      rethrow;
    }
  }

  @override
  Future<void> sendPromptWithKey(String text, String key) =>
      sendPrompt(text, idempotencyKey: key);

  @override
  Future<void> cancel() async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null || _disposed) return;
    await connection.sendNotification('session/cancel', {
      'sessionId': sessionId,
    });
  }

  Future<void> closeSession() async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null || _disposed) return;
    await connection.sendRequest<Object?>('session/close', {
      'sessionId': sessionId,
    });
    _sessionId = null;
    _turnActive = false;
    _emit(const AcpDisconnected());
  }

  @override
  Future<void> closeRemoteSession() => closeSession();

  Future<AcpV2SessionList> listSessions({String? cwd, String? cursor}) async {
    final connection = _connection;
    if (connection == null || _disposed) {
      throw StateError(AppStrings.current.t('acp.errorNotConnected'));
    }
    final result = await connection.sendRequest<Map<String, dynamic>>(
      'session/list',
      {'cwd': ?cwd, 'cursor': ?cursor},
    );
    return AcpV2SessionList(
      sessions: [
        for (final raw in _asMaps(result['sessions']))
          if (raw['sessionId'] is String && raw['cwd'] is String)
            AcpV2SessionInfo(
              sessionId: raw['sessionId'] as String,
              cwd: raw['cwd'] as String,
              additionalDirectories:
                  _asStrings(raw['additionalDirectories']) ?? const [],
              title: _asString(raw['title']),
              updatedAt: _asString(raw['updatedAt']),
              meta: raw['_meta'] is Map ? _asMap(raw['_meta']) : null,
            ),
      ],
      nextCursor: _asString(result['nextCursor']),
    );
  }

  Future<void> authenticate(String methodId) async {
    final connection = _connection;
    if (connection == null || _disposed) {
      throw StateError(AppStrings.current.t('acp.errorNotConnected'));
    }
    if (!_authMethods.any(
      (method) => method.methodId == methodId && method.type == 'agent',
    )) {
      throw ArgumentError.value(methodId, 'methodId');
    }
    await connection.sendRequest<Object?>('auth/login', {'methodId': methodId});
  }

  Future<void> logout() async {
    final connection = _connection;
    if (connection == null || _disposed || _authMethods.isEmpty) return;
    await connection.sendRequest<Object?>('auth/logout', const {});
  }

  Future<Map<String, dynamic>> authStatus() async {
    final connection = _connection;
    if (connection == null || _disposed) {
      throw StateError(AppStrings.current.t('acp.errorNotConnected'));
    }
    final auth = _optionalMap(_agentCapabilities['auth']);
    if (auth?['status'] is! Map) {
      throw UnsupportedError('ACP v2 auth/status was not advertised.');
    }
    return connection.sendRequest<Map<String, dynamic>>(
      'auth/status',
      const {},
    );
  }

  Future<void> cancelToolCall(String toolCallId) async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null || _disposed) return;
    await connection.sendRequest<Object?>('tool_call/cancel', {
      'sessionId': sessionId,
      'toolCallId': toolCallId,
    });
  }

  Future<void> cancelTerminal(String terminalId) async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null || _disposed) return;
    await connection.sendRequest<Object?>('terminal/cancel', {
      'sessionId': sessionId,
      'terminalId': terminalId,
    });
  }

  void _onSessionUpdate(dynamic params) {
    final outer = _asMap(params);
    final sessionId = _asString(outer['sessionId']);
    final update = _asMap(outer['update']);
    if (sessionId == null) return;
    final type = _asString(update['sessionUpdate']);
    if (type == null) return;
    switch (type) {
      case 'user_message_chunk':
      case 'agent_message_chunk':
      case 'agent_thought_chunk':
      case 'session_message_chunk':
        _onMessageChunk(sessionId, update, type);
      case 'user_message':
      case 'agent_message':
      case 'agent_thought':
      case 'session_message':
        _onMessageUpsert(sessionId, update, type);
      case 'state_update':
        _onStateUpdate(sessionId, update);
      case 'tool_call_update':
        _onToolCallUpdate(sessionId, update);
      case 'tool_call_content_chunk':
        final toolCallId = _asString(update['toolCallId']);
        final content = _asMap(update['content']);
        if (toolCallId != null && update['content'] is Map) {
          _emit(
            AcpToolCallContentChunk(
              sessionId: sessionId,
              toolCallId: toolCallId,
              content: content,
              meta: _optionalMap(update['_meta']),
            ),
          );
        }
      case 'terminal_update':
        _onTerminalUpdate(sessionId, update);
      case 'terminal_output_chunk':
        final terminalId = _asString(update['terminalId']);
        final data = _decodeBase64(update['data']);
        if (terminalId != null && data != null) {
          _emit(
            AcpTerminalOutputChunk(
              sessionId: sessionId,
              terminalId: terminalId,
              data: data,
              meta: _optionalMap(update['_meta']),
            ),
          );
        }
      case 'plan_update':
        _onPlanUpdate(sessionId, update);
      case 'plan_removed':
        final planId = _asString(update['planId']);
        if (planId != null) {
          _emit(
            AcpPlanRemoved(
              sessionId: sessionId,
              planId: planId,
              meta: _optionalMap(update['_meta']),
            ),
          );
        }
      case 'available_commands_update':
        _emit(
          AcpAvailableCommandsUpdate(
            sessionId: sessionId,
            commands: _asMaps(update['availableCommands']),
            meta: _optionalMap(update['_meta']),
          ),
        );
      case 'config_option_update':
        _adoptConfigOptions(update['configOptions']);
      case 'session_info_update':
        _emit(
          AcpSessionInfoUpdate(
            sessionId: sessionId,
            raw: update,
            title: _asString(update['title']),
            updatedAt: _asString(update['updatedAt']),
            meta: _optionalMap(update['_meta']),
          ),
        );
      case 'usage_update':
        final used = update['used'];
        final size = update['size'];
        if (used is int && size is int) {
          _emit(AcpUsage(used: used, size: size));
        }
      case 'notice':
        final title = _asString(update['title']);
        if (title != null) {
          final description = _asString(update['description']);
          _emit(
            AcpNotice(
              description == null || description.isEmpty
                  ? title
                  : '$title\n$description',
            ),
          );
        }
      case 'compaction_update':
        final compactionId = _asString(update['compactionId']);
        if (compactionId != null) {
          _emit(
            AcpCompactionUpdate(
              sessionId: sessionId,
              compactionId: compactionId,
              raw: update,
            ),
          );
        }
      case 'compaction_summary_chunk':
        final compactionId = _asString(update['compactionId']);
        if (compactionId != null && update['content'] is Map) {
          _emit(
            AcpCompactionSummaryChunk(
              sessionId: sessionId,
              compactionId: compactionId,
              content: _asMap(update['content']),
            ),
          );
        }
      case 'replay_complete':
        _emit(AcpReplayComplete(sessionId));
      case 'subagent_update':
        _onSubagentUpdate(sessionId, update);
      default:
        _emit(AcpV2UnknownUpdate(sessionId: sessionId, raw: update));
    }
  }

  AcpMessageRole _messageRole(String type) => switch (type) {
    'user_message' || 'user_message_chunk' => AcpMessageRole.user,
    'agent_thought' || 'agent_thought_chunk' => AcpMessageRole.thought,
    'session_message' || 'session_message_chunk' => AcpMessageRole.session,
    _ => AcpMessageRole.agent,
  };

  void _onMessageChunk(
    String sessionId,
    Map<String, dynamic> update,
    String type,
  ) {
    final messageId = _asString(update['messageId']);
    if (messageId == null || update['content'] is! Map) return;
    _emit(
      AcpMessageChunk(
        sessionId: sessionId,
        messageId: messageId,
        role: _messageRole(type),
        content: _asMap(update['content']),
        meta: _optionalMap(update['_meta']),
      ),
    );
  }

  void _onMessageUpsert(
    String sessionId,
    Map<String, dynamic> update,
    String type,
  ) {
    final messageId = _asString(update['messageId']);
    if (messageId == null) return;
    _emit(
      AcpMessageUpsert(
        sessionId: sessionId,
        messageId: messageId,
        role: _messageRole(type),
        content: _asMaps(update['content']),
        contentProvided: update.containsKey('content'),
        meta: _optionalMap(update['_meta']),
        senderSessionId: _asString(update['senderSessionId']),
        recipientSessionId: _asString(update['recipientSessionId']),
        senderMessageId: _asString(update['senderMessageId']),
        recipientMessageId: _asString(update['recipientMessageId']),
      ),
    );
  }

  void _onStateUpdate(String sessionId, Map<String, dynamic> update) {
    final state = _asString(update['state']);
    if (state == null) return;
    final background = update['background'] is List
        ? _asMaps(update['background'])
        : null;
    _emit(
      AcpStateUpdate(
        sessionId: sessionId,
        state: state,
        stopReason: _asString(update['stopReason']),
        background: background,
        meta: _optionalMap(update['_meta']),
      ),
    );
    if (sessionId != _sessionId) return;
    if (state == 'running' || state == 'requires_action') {
      _turnActive = true;
    } else if (state == 'idle' && _turnActive) {
      _turnActive = false;
      _emit(const AcpTurnEnd());
    }
  }

  void _onToolCallUpdate(String sessionId, Map<String, dynamic> update) {
    final toolCallId = _asString(update['toolCallId']);
    if (toolCallId == null) return;
    _emit(
      AcpToolCallUpsert(
        sessionId: sessionId,
        toolCallId: toolCallId,
        raw: update,
        name: _asString(update['name']),
        title: _asString(update['title']),
        kind: _asString(update['kind']),
        status: _asString(update['status']),
        content: update['content'] is List ? _asMaps(update['content']) : null,
        contentProvided: update.containsKey('content'),
        locations: update['locations'] is List
            ? _asMaps(update['locations'])
            : null,
        rawInput: update['rawInput'],
        rawOutput: update['rawOutput'],
        capabilities: _optionalMap(update['capabilities']),
        meta: _optionalMap(update['_meta']),
      ),
    );
  }

  void _onTerminalUpdate(String sessionId, Map<String, dynamic> update) {
    final terminalId = _asString(update['terminalId']);
    if (terminalId == null) return;
    final output = _optionalMap(update['output']);
    _emit(
      AcpTerminalUpdate(
        sessionId: sessionId,
        terminalId: terminalId,
        raw: update,
        command: _asString(update['command']),
        cwd: _asString(update['cwd']),
        output: output == null ? null : _decodeBase64(output['data']),
        outputProvided: update.containsKey('output'),
        exitStatus: _optionalMap(update['exitStatus']),
        exitStatusProvided: update.containsKey('exitStatus'),
        size: _optionalMap(update['size']),
        capabilities: _optionalMap(update['capabilities']),
        meta: _optionalMap(update['_meta']),
      ),
    );
  }

  void _onPlanUpdate(String sessionId, Map<String, dynamic> update) {
    final plan = _asMap(update['plan']);
    final planId = _asString(plan['planId']);
    final type = _asString(plan['type']);
    if (planId == null || type == null) return;
    _emit(
      AcpPlanUpdate(
        sessionId: sessionId,
        planId: planId,
        type: type,
        entries: type == 'items'
            ? [
                for (final entry in _asMaps(plan['entries']))
                  if (entry['content'] is String &&
                      entry['priority'] is String &&
                      entry['status'] is String)
                    AcpPlanEntry(
                      content: entry['content'] as String,
                      priority: entry['priority'] as String,
                      status: entry['status'] as String,
                    ),
              ]
            : null,
        markdown: type == 'markdown' ? _asString(plan['content']) : null,
        path: _asString(plan['path']),
        meta: _optionalMap(plan['_meta']),
      ),
    );
  }

  void _onSubagentUpdate(String sessionId, Map<String, dynamic> update) {
    final childSessionId = _asString(update['sessionId']);
    if (childSessionId == null) return;
    _emit(
      AcpSubagentUpdate(
        parentSessionId: sessionId,
        childSessionId: childSessionId,
        raw: update,
        title: _asString(update['title']),
        description: _asString(update['description']),
        capabilities: _optionalMap(update['capabilities']),
        state: _optionalMap(update['state']),
        cwd: _asString(update['cwd']),
        additionalDirectories: _asStrings(update['additionalDirectories']),
        meta: _optionalMap(update['_meta']),
      ),
    );
  }

  void _adoptConfigOptions(Object? raw) {
    _configOptions = List.unmodifiable(_asMaps(raw));
    _saySettings();
  }

  void _saySettings() {
    final choices = <AcpSetting>[];
    for (final option in _configOptions) {
      final setting = _settingOf(option);
      if (setting != null) choices.add(setting);
    }
    _settings = AcpSettings(List.unmodifiable(choices));
    _emit(_settings!);
  }

  AcpSetting? _settingOf(Map<String, dynamic> option) {
    final id = _asString(option['configId']);
    final name = _asString(option['name']);
    final type = _asString(option['type']);
    if (id == null || name == null || type == null) return null;
    final changing = _changing.contains(id);
    if (type == 'boolean') {
      final current = option['currentValue'];
      if (current is! bool) return null;
      return AcpSetting(
        id: id,
        name: name,
        description: _asString(option['description']),
        value: current.toString(),
        options: const [
          AcpSettingOption(value: 'true', name: 'On'),
          AcpSettingOption(value: 'false', name: 'Off'),
        ],
        changing: changing,
      );
    }
    if (type != 'select' || option['currentValue'] is! String) return null;
    final rawOptions = option['options'];
    if (rawOptions is! List || rawOptions.isEmpty) return null;
    final choices = <AcpSettingOption>[];
    final grouped =
        rawOptions.first is Map &&
        rawOptions.first is Map<String, dynamic> &&
        (_asMap(rawOptions.first).containsKey('groupId') ||
            _asMap(rawOptions.first).containsKey('options'));
    if (grouped) {
      for (final rawGroup in _asMaps(rawOptions)) {
        final groupName = _asString(rawGroup['name']);
        for (final rawChoice in _asMaps(rawGroup['options'])) {
          final value = _asString(rawChoice['value']);
          final choiceName = _asString(rawChoice['name']);
          if (value == null || choiceName == null) continue;
          choices.add(
            AcpSettingOption(
              value: value,
              name: choiceName,
              description: _asString(rawChoice['description']),
              group: groupName,
            ),
          );
        }
      }
    } else {
      for (final rawChoice in _asMaps(rawOptions)) {
        final value = _asString(rawChoice['value']);
        final choiceName = _asString(rawChoice['name']);
        if (value == null || choiceName == null) continue;
        choices.add(
          AcpSettingOption(
            value: value,
            name: choiceName,
            description: _asString(rawChoice['description']),
          ),
        );
      }
    }
    return AcpSetting(
      id: id,
      name: name,
      description: _asString(option['description']),
      value: option['currentValue'] as String,
      options: List.unmodifiable(choices),
      changing: changing,
    );
  }

  void _setOptionValue(Map<String, dynamic> option, String value) {
    final id = option['configId'];
    _configOptions = List.unmodifiable([
      for (final current in _configOptions)
        if (current['configId'] != id)
          current
        else
          {
            ...current,
            'currentValue': current['type'] == 'boolean'
                ? value == 'true'
                : value,
          },
    ]);
  }

  @override
  Future<void> setSetting(String id, String value) async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null || _disposed) {
      throw AcpException(AppStrings.current.t('acp.errorNotConnected'));
    }
    final setting = _settings?[id];
    if (setting == null ||
        !setting.options.any((option) => option.value == value)) {
      throw AcpException(AppStrings.current.t('workbench.settingNotOffered'));
    }
    final option = _configOptions
        .where((option) => option['configId'] == id)
        .firstOrNull;
    if (option == null) {
      throw AcpException(AppStrings.current.t('workbench.settingNotOffered'));
    }
    final boolean = option['type'] == 'boolean';
    _changing.add(id);
    _saySettings();
    try {
      final result = await connection.sendRequest<Map<String, dynamic>>(
        'session/set_config_option',
        {
          'sessionId': sessionId,
          'configId': id,
          'type': boolean ? 'boolean' : 'id',
          'value': boolean ? value == 'true' : value,
        },
      );
      if (result['configOptions'] is List) {
        _adoptConfigOptions(result['configOptions']);
      } else {
        _setOptionValue(option, value);
        _saySettings();
      }
    } on Object catch (error) {
      throw AcpException(
        TransportSecurity.redactText(
          error is RequestError ? error.message : error.toString(),
        ),
      );
    } finally {
      _changing.remove(id);
      _saySettings();
    }
  }

  Future<void> _preferDshAccountModel() async {
    for (final option in _configOptions) {
      if (option['configId'] != 'model' || option['type'] != 'select') {
        continue;
      }
      final choices = _settings?['model']?.options ?? const [];
      for (final choice in choices) {
        if (!choice.value.startsWith('["deepseek-account"')) continue;
        if (option['currentValue'] == choice.value) return;
        try {
          await setSetting('model', choice.value);
        } on Object {
          // Older dsh builds may not implement config options; keep the
          // default model rather than failing the whole session.
        }
        return;
      }
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _cancelPermissions();
    _connection?.close();
    _connection = null;
    final transport = _transportHandle;
    _transportHandle = null;
    await transport?.close();
    if (!_events.isClosed) await _events.close();
  }
}

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

Map<String, dynamic>? _optionalMap(Object? value) =>
    value is Map ? _asMap(value) : null;

List<Map<String, dynamic>> _asMaps(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is Map) _asMap(item),
      ]
    : const [];

String? _asString(Object? value) => value is String ? value : null;

List<String>? _asStrings(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is String) item,
      ]
    : null;

List<int>? _decodeBase64(Object? value) {
  if (value is! String) return null;
  try {
    return base64Decode(value);
  } on FormatException {
    return null;
  }
}
