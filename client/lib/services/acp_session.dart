import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:a2ui_core/a2ui_core.dart' show BasicCatalog;
import 'package:acp_dart/acp_dart.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../a2ui/agent_catalog.dart';
import '../l10n/app_strings.dart';

import '../models/mini_app.dart';
import 'bridge_agents.dart';
import 'bridge_credentials.dart';
import 'local_agents.dart';
import 'transport_security.dart';

const _maxTransportFrameBytes = 16 * 1024 * 1024;

sealed class AcpEvent {
  const AcpEvent();
}

class AcpConnected extends AcpEvent {
  const AcpConnected(this.sessionId);
  final String sessionId;
}

class AcpDisconnected extends AcpEvent {
  const AcpDisconnected();
}

class AcpTextChunk extends AcpEvent {
  const AcpTextChunk(this.text);
  final String text;
}

/// A user turn replayed from persisted history (StepCode resume).
class AcpUserText extends AcpEvent {
  const AcpUserText(this.text);
  final String text;
}

class AcpThoughtChunk extends AcpEvent {
  const AcpThoughtChunk(this.text);
  final String text;
}

class AcpDiff {
  const AcpDiff({required this.path, required this.newText, this.oldText});

  final String path;
  final String? oldText;
  final String newText;
}

class AcpToolCall extends AcpEvent {
  const AcpToolCall({
    required this.toolCallId,
    required this.title,
    required this.status,
    this.kind,
    this.rawInput,
    this.rawOutput,
    this.diffs = const [],
    this.texts = const [],
    this.images = const [],
    this.resources = const [],
    this.partial = false,
    this.contentProvided = false,
  });

  final String toolCallId;
  final String title;
  final String status;
  final String? kind;
  final Object? rawInput;
  final Object? rawOutput;
  final List<AcpDiff> diffs;
  final List<String> texts;
  final List<AcpImage> images;
  final List<AcpResource> resources;

  /// True for a partial `ToolCallUpdate`; omitted fields are empty/null.
  final bool partial;

  /// True when the wire update carried a `content` list (even an empty one).
  final bool contentProvided;
}

class AcpPlanEntry {
  const AcpPlanEntry({
    required this.content,
    required this.status,
    required this.priority,
  });

  final String content;
  final String status;
  final String priority;
}

class AcpPlan extends AcpEvent {
  const AcpPlan(this.entries);
  final List<AcpPlanEntry> entries;
}

/// Per-turn token accounting returned by ACP `PromptResponse.usage`.
class AcpTurnUsage extends AcpEvent {
  const AcpTurnUsage({
    required this.inputTokens,
    required this.outputTokens,
    required this.totalTokens,
    this.cachedReadTokens,
    this.cachedWriteTokens,
    this.thoughtTokens,
  });

  final int inputTokens;
  final int outputTokens;
  final int totalTokens;
  final int? cachedReadTokens;
  final int? cachedWriteTokens;
  final int? thoughtTokens;
}

class AcpA2ui extends AcpEvent {
  const AcpA2ui(this.messages);
  final List<Map<String, dynamic>> messages;
}

class AcpImage extends AcpEvent {
  const AcpImage({required this.data, required this.mimeType, this.uri});

  final String data;
  final String mimeType;
  final String? uri;
}

class AcpResource extends AcpEvent {
  const AcpResource({
    required this.name,
    required this.uri,
    this.mimeType,
    this.description,
    this.size,
  });

  final String name;
  final String uri;
  final String? mimeType;
  final String? description;
  final int? size;
}

class AcpUsage extends AcpEvent {
  const AcpUsage({required this.used, required this.size});
  final int used;
  final int size;
}

/// Non-fatal diagnostic from an agent runtime (warnings, credit notices).
class AcpNotice extends AcpEvent {
  const AcpNotice(this.message);
  final String message;
}

String formatTokenCount(int value) {
  if (value >= 1000000) {
    return '${(value / 1000000).toStringAsFixed(1)}M';
  }
  if (value >= 1000) {
    return '${(value / 1000).toStringAsFixed(1)}k';
  }
  return '$value';
}

class AcpPermissionOption {
  const AcpPermissionOption({
    required this.id,
    required this.name,
    required this.kind,
  });

  final String id;
  final String name;
  final String kind;
}

class AcpPermissionRequest extends AcpEvent {
  const AcpPermissionRequest({
    required this.id,
    required this.toolName,
    required this.options,
  });

  final String id;
  final String toolName;
  final List<AcpPermissionOption> options;
}

class AcpTurnEnd extends AcpEvent {
  const AcpTurnEnd();
}

/// The agent let its request [id] go before the user answered: nobody came in
/// time, or the turn is over. Nothing is left to answer.
class AcpPermissionClosed extends AcpEvent {
  const AcpPermissionClosed(this.id);
  final String id;
}

/// The settings every session is asked about by the same name.
abstract final class AcpSettingIds {
  static const model = 'model';

  /// How hard the agent thinks before it answers, where it has a say.
  static const thinking = 'thinking';

  /// What the agent does before a tool changes anything.
  static const permission = 'permission';

  /// The agent's own modes for a session, such as build and plan.
  static const mode = 'mode';

  /// The ones the app names itself and remembers for the next task; the
  /// rest are whatever an agent offers, named as it names them.
  static const wellKnown = {model, thinking, permission, mode};
}

/// One value a setting can be given.
class AcpSettingOption {
  const AcpSettingOption({
    required this.value,
    required this.name,
    this.description,
    this.group,
  });

  final String value;
  final String name;

  /// A line under the name: what the choice means, or where it leads.
  final String? description;

  /// The heading the agent files the choice under, when it files them.
  final String? group;
}

/// One thing the agent lets the user choose for its session: which model to
/// run on, how hard to think, what to ask about, or whatever else it offers.
class AcpSetting {
  const AcpSetting({
    required this.id,
    required this.name,
    required this.options,
    this.value,
    this.description,
    this.changing = false,
    this.pending = false,
  });

  final String id;

  /// As the agent names it; the well-known ones are named by the app.
  final String name;
  final String? description;

  /// What is in effect: what the agent last said, or what the user chose.
  final String? value;
  final List<AcpSettingOption> options;

  /// The agent is being asked to change it now.
  final bool changing;

  /// Chosen while the agent had nothing running: it goes with the next turn.
  final bool pending;

  AcpSettingOption? get current {
    final value = this.value;
    if (value == null) return null;
    for (final option in options) {
      if (option.value == value) return option;
    }
    return null;
  }

  AcpSetting copyWith({String? value, bool? changing, bool? pending}) {
    return AcpSetting(
      id: id,
      name: name,
      description: description,
      options: options,
      value: value ?? this.value,
      changing: changing ?? this.changing,
      pending: pending ?? this.pending,
    );
  }
}

/// What the agent lets the user choose for its session, as it last said. A
/// whole answer: it takes the place of what was said before.
class AcpSettings extends AcpEvent {
  const AcpSettings(this.choices);

  static const none = AcpSettings([]);

  final List<AcpSetting> choices;

  AcpSetting? operator [](String id) {
    for (final choice in choices) {
      if (choice.id == id) return choice;
    }
    return null;
  }

  /// The same answer with [changed] in place of the setting of its id.
  AcpSettings withSetting(AcpSetting changed) => AcpSettings([
    for (final choice in choices)
      if (choice.id == changed.id) changed else choice,
    if (this[changed.id] == null) changed,
  ]);

  /// The same answer, with the setting [id] being changed or not.
  AcpSettings changing(String id, bool changing) {
    final choice = this[id];
    return choice == null
        ? this
        : withSetting(choice.copyWith(changing: changing));
  }
}

class AcpFailure extends AcpEvent {
  const AcpFailure(this.message);
  final String message;
}

class AcpException implements Exception {
  const AcpException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Extracts A2UI envelopes from a text block or a `_meta.a2ui` value.
///
/// Returns null unless every envelope carries an A2UI version and one of the
/// A2UI lifecycle keys. This prevents ordinary JSON from being fed to the
/// renderer.
List<Map<String, dynamic>>? extractA2uiMessages(Object? value) {
  Object? decoded = value;
  if (value is String) {
    final text = value.trim();
    if (!text.startsWith('{') && !text.startsWith('[')) return null;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  if (decoded is Map && decoded['a2ui'] is List) {
    decoded = decoded['a2ui'];
  }

  final items = decoded is List ? decoded : [decoded];
  final messages = <Map<String, dynamic>>[];
  for (final item in items) {
    if (item is! Map) return null;
    final message = item.cast<String, dynamic>();
    final version = message['version'];
    final isA2ui =
        version is String &&
        (message.containsKey('createSurface') ||
            message.containsKey('updateComponents') ||
            message.containsKey('updateDataModel') ||
            message.containsKey('deleteSurface'));
    if (!isA2ui) return null;
    messages.add(message);
  }
  return messages.isEmpty ? null : messages;
}

/// A live agent conversation, regardless of the wire protocol underneath.
/// The chat page only depends on this surface.
abstract class AgentSession {
  Stream<AcpEvent> get events;
  String? get sessionId;
  bool get isConnected;
  String get diagnostic;

  /// What the agent lets the user choose for this session, as it last said;
  /// null until it has said.
  AcpSettings? get settings;

  Future<void> sendPrompt(String text);
  Future<void> cancel();
  Future<void> respondPermission(String requestId, String optionId);
  Future<void> cancelPermission(String requestId);

  /// Asks the agent to set [id] to [value]. What is in effect afterwards comes
  /// as an [AcpSettings] event; the future fails, with the reason, when the
  /// agent will not.
  Future<void> setSetting(String id, String value);
  Future<void> dispose();
}

/// What a session raised before anything listened to its events.
///
/// A broadcast stream drops what arrives without a listener, and StepCode
/// reports an MCP server that cannot start while the client is still waiting
/// for `initialize`, which is before the page subscribes. The page takes these
/// right after it subscribes.
class EarlyEvents {
  EarlyEvents({this.limit = 20});

  final int limit;
  final List<AcpEvent> _events = [];

  /// Passes [event] to [stream], or keeps it while the stream has no listener.
  void deliver(AcpEvent event, StreamController<AcpEvent> stream) {
    if (stream.hasListener) {
      stream.add(event);
    } else if (_events.length < limit) {
      _events.add(event);
    }
  }

  /// The kept events, oldest first. Nothing is kept afterwards.
  List<AcpEvent> take() {
    final events = List<AcpEvent>.of(_events);
    _events.clear();
    return events;
  }
}

class AcpSession implements AgentSession {
  AcpSession._(this._events);

  final StreamController<AcpEvent> _events;
  final EarlyEvents _early = EarlyEvents(limit: 1000);
  final Map<String, Completer<RequestPermissionResponse>> _pendingPermissions =
      {};
  int _permissionSeq = 0;
  Process? _process;
  StreamSubscription<String>? _stderrSub;
  AcpStream? _stream;
  ClientSideConnection? _connection;
  String? _sessionId;
  bool _disposed = false;
  bool _preferDshAccount = false;
  String _lastStderr = '';

  /// Stands in for the way to an agent while under test: it hands back
  /// both ends of what the agent would say. Null in normal use.
  @visibleForTesting
  static AcpStream Function(AcpSpec spec, String? target)? debugStreamFactory;

  /// What the agent said its session can be set to, as it last said.
  List<SessionConfigOption> _configOptions = const [];
  List<ModelInfo> _availableModels = const [];
  String? _currentModelId;
  SessionModeState? _modes;
  String? _currentModeId;
  AcpSettings? _settings;

  /// The settings the agent is being asked to change right now.
  final Set<String> _changing = {};

  @override
  Stream<AcpEvent> get events => _events.stream;

  /// Events raised while the session was still opening, including history
  /// replayed by `session/load`. The first subscriber takes them in order.
  List<AcpEvent> takeEarlyEvents() => _early.take();

  void _emit(AcpEvent event) {
    if (_disposed || _events.isClosed) return;
    _early.deliver(event, _events);
  }

  @override
  String? get sessionId => _sessionId;

  @override
  bool get isConnected => _sessionId != null;

  @override
  String get diagnostic => TransportSecurity.redactText(_lastStderr.trim());

  @override
  AcpSettings? get settings => _settings;

  static String? _localAgentId(AcpTransportKind kind) => switch (kind) {
    AcpTransportKind.mcode => 'mcode',
    AcpTransportKind.dsh => 'dsh',
    AcpTransportKind.claude => 'claude',
    AcpTransportKind.codex => 'codex',
    _ => null,
  };

  /// Local agent on the same Mac: speak ACP over stdio instead of bouncing
  /// through the bridge socket. LAN and remote targets keep the bridge path.
  static Future<AcpSpec?> _localDirectSpec(AcpSpec spec, String? target) async {
    if (!Platform.isMacOS) return null;
    final id = _localAgentId(spec.transport);
    if (id == null) return null;
    final uri = Uri.tryParse(target ?? spec.target);
    if (uri == null || !TransportSecurity.isLoopbackHost(uri.host)) {
      return null;
    }
    // A direct local process has no bridge to rewrite `session/new` into
    // `session/load` or `session/resume`. Keep existing sessions on the bridge
    // path instead of silently opening a new local session.
    final session = uri.queryParameters['session'];
    if (session != null && session.isNotEmpty) return null;
    return AcpSpec(
      transport: AcpTransportKind.local,
      target: id,
      cwd: uri.queryParameters['cwd'] ?? spec.cwd,
    );
  }

  static Future<AcpSession> connect(
    MiniApp app, {
    String? target,
    bool preferLocal = false,
  }) async {
    final spec = app.acp;
    if (spec == null) {
      throw FormatException(AppStrings.current.t('acp.errorMissingConfig'));
    }
    // DSH's first-party account model is the intended default for this
    // integration (the user is signed in); the API-key route remains when the
    // agent does not advertise an account model.
    final preferDsh = spec.transport == AcpTransportKind.dsh;
    if (preferLocal) {
      final direct = await _localDirectSpec(spec, target);
      if (direct != null) {
        final events = StreamController<AcpEvent>.broadcast();
        final session = AcpSession._(events).._preferDshAccount = preferDsh;
        try {
          await session._start(direct);
          return session;
        } on Object {
          // The local CLI may be present but broken; fall back to the
          // loopback bridge on the same machine.
          await session.dispose();
        }
      }
    }
    final events = StreamController<AcpEvent>.broadcast();
    final session = AcpSession._(events).._preferDshAccount = preferDsh;
    try {
      await session._start(spec, target: target);
      return session;
    } on Object {
      await session.dispose();
      rethrow;
    }
  }

  AcpStream _watchStream(AcpStream source) {
    return AcpStream(
      readable: source.readable.transform(
        StreamTransformer<
          Map<String, dynamic>,
          Map<String, dynamic>
        >.fromHandlers(
          handleDone: (sink) {
            _onConnectionClosed();
            sink.close();
          },
        ),
      ),
      writable: source.writable,
      send: source.send,
    );
  }

  void _onConnectionClosed() {
    if (_disposed) return;
    _sessionId = null;
    for (final pending in _pendingPermissions.values) {
      if (!pending.isCompleted) {
        pending.complete(
          RequestPermissionResponse(outcome: CancelledOutcome()),
        );
      }
    }
    _pendingPermissions.clear();
    _emit(const AcpDisconnected());
  }

  Future<void> _start(AcpSpec spec, {String? target}) async {
    final client = _AcpClient(this);
    final (stream, workspace) = await _transport(spec, target);
    _stream = stream;
    _connection = ClientSideConnection((_) => client, _watchStream(stream));

    final initialized = await _connection!.initialize(
      InitializeRequest(
        protocolVersion: 1,
        clientCapabilities: ClientCapabilities(
          meta: {
            'a2ui': {
              'versions': ['1.0'],
              'catalogs': [BasicCatalog.v1_0Id, agentCatalogId],
            },
          },
        ),
      ),
    );
    if (initialized.protocolVersion < 1) {
      throw AcpException(AppStrings.current.t('acp.errorUnsupported'));
    }

    final session = await _connection!.newSession(
      NewSessionRequest(cwd: workspace, mcpServers: const []),
    );
    _sessionId = session.sessionId;
    // What the agent said first: preferring a model changes it, and says so.
    _adoptSettings(session);
    if (_preferDshAccount) {
      await _preferDshAccountModel(session);
    }
    _emit(AcpConnected(session.sessionId));
  }

  /// The way to the agent, and the folder its session runs in.
  Future<(AcpStream, String)> _transport(AcpSpec spec, String? target) async {
    // A bridge token is sent as a header; the URL that reaches the socket is
    // the one that was saved, and it holds no credential.
    final headers = await BridgeCredentials.headersFor(
      target ?? spec.target,
      bridge: BridgeAgent.forTransport(spec.transport) != null,
    );
    final standIn = debugStreamFactory;
    if (standIn != null) {
      return (
        standIn(spec, target),
        spec.cwd ?? Platform.environment['HOME'] ?? Directory.current.path,
      );
    }
    String workspace;
    AcpStream stream;
    switch (spec.transport) {
      case AcpTransportKind.local:
        final resolved = await LocalAgents.resolveLocal(
          spec.target,
          spec.args,
          cwd: spec.cwd,
        );
        if (resolved == null) {
          throw AcpException(
            AppStrings.current.t(
              'acp.errorLocalNotFound',
              args: {'target': spec.target},
            ),
          );
        }
        final (executable, args) = resolved;
        workspace =
            spec.cwd ?? Platform.environment['HOME'] ?? Directory.current.path;
        _process = await Process.start(
          executable,
          args,
          workingDirectory: workspace,
          environment: {
            ...await LocalAgents.processEnvironment(),
            // Prevent a dsh plugin loaded by this child from starting a
            // second bridge on the shared port.
            'AGENT_SHELL_BRIDGE_CHILD': '1',
            'STEP_AGENT_SHELL_CHILD': '1',
          },
        );
        _stderrSub = _process!.stderr
            .transform(const Utf8Decoder(allowMalformed: true))
            .listen((chunk) {
              _lastStderr = '$_lastStderr$chunk';
              if (_lastStderr.length > 8000) {
                _lastStderr = _lastStderr.substring(_lastStderr.length - 8000);
              }
            }, onError: (_) {});
        stream = ndJsonStream(_process!.stdout, _process!.stdin);
      case AcpTransportKind.websocket:
      case AcpTransportKind.zcode:
      case AcpTransportKind.mcode:
      case AcpTransportKind.dsh:
      case AcpTransportKind.claude:
      case AcpTransportKind.codex:
        workspace =
            spec.cwd ?? Platform.environment['HOME'] ?? Directory.current.path;
        stream = createWebSocketStream(
          target ?? spec.target,
          options: WebSocketStreamOptions(
            maxMessageBytes: _maxTransportFrameBytes,
            headers: headers.isEmpty ? null : headers,
          ),
        );
      case AcpTransportKind.http:
        workspace =
            spec.cwd ?? Platform.environment['HOME'] ?? Directory.current.path;
        stream = createHttpStream(
          spec.target,
          options: HttpStreamOptions(
            headers: headers,
            maxMessageBytes: _maxTransportFrameBytes,
          ),
        );
      case AcpTransportKind.step:
        throw AcpException(AppStrings.current.t('acp.errorUnsupported'));
    }
    return (stream, workspace);
  }

  /// Takes what the agent said its session can be set to.
  void _adoptSettings(NewSessionResponse response) {
    _configOptions = response.configOptions ?? const [];
    final models = response.models;
    _availableModels = models?.availableModels ?? const [];
    _currentModelId = models?.currentModelId;
    _modes = response.modes;
    _currentModeId = response.modes?.currentModeId;
    _saySettings();
  }

  /// Says what the session can be set to, to whoever listens, and keeps it
  /// for whoever listens later.
  void _saySettings() {
    final choices = <AcpSetting>[];
    final hasModels = _availableModels.isNotEmpty;
    if (hasModels) {
      choices.add(
        AcpSetting(
          id: AcpSettingIds.model,
          name: 'Model',
          value: _currentModelId,
          options: List.unmodifiable([
            for (final model in _availableModels)
              AcpSettingOption(
                value: model.modelId,
                name: model.name,
                description: model.description,
              ),
          ]),
          changing: _changing.contains(AcpSettingIds.model),
        ),
      );
    }
    final modes = _modes;
    final hasModes = modes?.availableModes.isNotEmpty ?? false;
    if (modes != null && hasModes) {
      choices.add(
        AcpSetting(
          id: AcpSettingIds.mode,
          name: 'Mode',
          value: _currentModeId,
          options: List.unmodifiable([
            for (final mode in modes.availableModes)
              AcpSettingOption(
                value: mode.id,
                name: mode.name,
                description: mode.description,
              ),
          ]),
          changing: _changing.contains(AcpSettingIds.mode),
        ),
      );
    }
    // Said once: where the agent has a list of its own, a choice of the same
    // among its options is not said again. Claude Code tells of its mode both
    // ways.
    final said = {
      if (hasModels) AcpSettingIds.model,
      if (hasModes) AcpSettingIds.mode,
    };
    for (final option in _configOptions) {
      if (said.contains(option.id)) continue;
      final setting = _settingOf(option);
      if (setting != null) choices.add(setting);
    }
    final settings = _settings = AcpSettings(List.unmodifiable(choices));
    _emit(settings);
  }

  /// The setting behind one of the agent's options, or null for one that
  /// cannot be shown: a value that is not a choice.
  AcpSetting? _settingOf(SessionConfigOption option) {
    final changing = _changing.contains(option.id);
    if (option.type == 'boolean') {
      if (option.currentValue is! bool) return null;
      return AcpSetting(
        id: option.id,
        name: option.name,
        description: option.description,
        value: (option.currentValue as bool).toString(),
        options: const [
          AcpSettingOption(value: 'true', name: 'On'),
          AcpSettingOption(value: 'false', name: 'Off'),
        ],
        changing: changing,
      );
    }
    if (option.currentValue is! String) return null;
    final choices = <AcpSettingOption>[];
    final raw = option.options;
    AcpSettingOption choiceOf(
      SessionConfigSelectOption choice, [
      String? group,
    ]) => AcpSettingOption(
      value: choice.value,
      name: choice.name,
      description: choice.description,
      group: group,
    );
    if (raw is UngroupedSessionConfigSelectOptions) {
      choices.addAll(raw.options.map(choiceOf));
    } else if (raw is GroupedSessionConfigSelectOptions) {
      for (final group in raw.groups) {
        choices.addAll(
          group.options.map((choice) => choiceOf(choice, group.name)),
        );
      }
    }
    return AcpSetting(
      id: option.id,
      name: option.name,
      description: option.description,
      value: option.currentValue as String,
      options: List.unmodifiable(choices),
      changing: changing,
    );
  }

  /// Notes that the agent's option [option] now has [value], after it took it.
  void _setOptionValue(SessionConfigOption option, String value) {
    _configOptions = List.unmodifiable([
      for (final current in _configOptions)
        if (!identical(current, option) && current.id != option.id)
          current
        else
          SessionConfigOption(
            meta: current.meta,
            id: current.id,
            name: current.name,
            description: current.description,
            category: current.category,
            type: current.type,
            currentValue: current.type == 'boolean' ? value == 'true' : value,
            options: current.options,
          ),
    ]);
  }

  /// A change the agent told of in a kind of update this library does not
  /// know: which model is in effect, or which ones there are.
  void _onUnknownUpdate(Map<String, dynamic> raw) {
    try {
      switch (raw['sessionUpdate']) {
        case 'current_model_update':
          final id = raw['currentModelId'];
          if (id is String) _currentModelId = id;
        case 'available_models_update':
          final listed = raw['availableModels'];
          if (listed is List) {
            _availableModels = List.unmodifiable([
              for (final raw in listed)
                if (raw is Map) ModelInfo.fromJson(raw.cast<String, dynamic>()),
            ]);
          }
        default:
          return;
      }
      _saySettings();
    } on Object {
      // Said the way it was; the next answer sets it right.
    }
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
    _changing.add(id);
    _saySettings();
    try {
      if (id == AcpSettingIds.model && _availableModels.isNotEmpty) {
        await connection.setSessionModel(
          SetSessionModelRequest(sessionId: sessionId, modelId: value),
        );
        _currentModelId = value;
      } else if (id == AcpSettingIds.mode) {
        await connection.setSessionMode(
          SetSessionModeRequest(sessionId: sessionId, modeId: value),
        );
        _currentModeId = value;
      } else {
        final option = _configOptions
            .where((option) => option.id == id)
            .firstOrNull;
        // A yes-and-no option is asked in its own terms, and says so.
        final boolean = option?.type == 'boolean';
        final answer = await connection.setSessionConfigOption(
          SetSessionConfigOptionRequest(
            sessionId: sessionId,
            configId: id,
            value: boolean ? value == 'true' : value,
            type: boolean ? 'boolean' : null,
          ),
        );
        // Not every agent tells of the change; the one asked for stands.
        if (answer.configOptions.isNotEmpty) {
          _configOptions = answer.configOptions;
        } else if (option != null) {
          _setOptionValue(option, value);
        }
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

  /// dsh exposes two model groups: the API-key route and the signed-in
  /// DeepSeek account. Prefer the account model when the host offers it;
  /// users who are logged in get a working first-party model without an
  /// extra key.
  Future<void> _preferDshAccountModel(NewSessionResponse session) async {
    final connection = _connection;
    final configOptions = session.configOptions;
    if (connection == null || configOptions == null) return;
    for (final option in configOptions) {
      if (option.id != 'model' || option.type != 'select') continue;
      final choices = <SessionConfigSelectOption>[];
      final raw = option.options;
      if (raw is UngroupedSessionConfigSelectOptions) {
        choices.addAll(raw.options);
      } else if (raw is GroupedSessionConfigSelectOptions) {
        for (final group in raw.groups) {
          choices.addAll(group.options);
        }
      }
      SessionConfigSelectOption? account;
      for (final choice in choices) {
        if (choice.value.startsWith('["deepseek-account"')) {
          account = choice;
          break;
        }
      }
      if (account == null || option.currentValue == account.value) return;
      try {
        final answer = await connection.setSessionConfigOption(
          SetSessionConfigOptionRequest(
            sessionId: session.sessionId,
            configId: 'model',
            value: account.value,
          ),
        );
        // From the account on, it says, these are the models: said as it
        // does when the choice is made later.
        if (answer.configOptions.isNotEmpty) {
          _configOptions = answer.configOptions;
        } else {
          _setOptionValue(option, account.value);
        }
        _saySettings();
      } on Object {
        // Older dsh builds may not implement config options; keep the
        // default model rather than failing the whole session.
      }
      return;
    }
  }

  @override
  Future<void> sendPrompt(String text) async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null || _disposed) {
      throw StateError(AppStrings.current.t('acp.errorNotConnected'));
    }
    try {
      final response = await connection.prompt(
        PromptRequest(
          sessionId: sessionId,
          prompt: [TextContentBlock(type: 'text', text: text)],
        ),
      );
      final usage = response.usage;
      if (usage != null) {
        _emit(
          AcpTurnUsage(
            inputTokens: usage.inputTokens,
            outputTokens: usage.outputTokens,
            totalTokens: usage.totalTokens,
            cachedReadTokens: usage.cachedReadTokens,
            cachedWriteTokens: usage.cachedWriteTokens,
            thoughtTokens: usage.thoughtTokens,
          ),
        );
      }
    } finally {
      if (!_disposed) _emit(const AcpTurnEnd());
    }
  }

  @override
  Future<void> cancel() async {
    final connection = _connection;
    final sessionId = _sessionId;
    if (connection == null || sessionId == null) return;
    await connection.cancel(CancelNotification(sessionId: sessionId));
  }

  @override
  Future<void> respondPermission(String requestId, String optionId) async {
    final completer = _pendingPermissions.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    completer.complete(
      RequestPermissionResponse(outcome: SelectedOutcome(optionId: optionId)),
    );
  }

  @override
  Future<void> cancelPermission(String requestId) async {
    final completer = _pendingPermissions.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    completer.complete(RequestPermissionResponse(outcome: CancelledOutcome()));
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    for (final completer in _pendingPermissions.values) {
      if (!completer.isCompleted) {
        completer.complete(
          RequestPermissionResponse(outcome: CancelledOutcome()),
        );
      }
    }
    _pendingPermissions.clear();

    _connection = null;
    try {
      await _stream?.writable.close();
    } on Object {
      // Already closed.
    }
    _stream = null;
    await _stderrSub?.cancel();
    _stderrSub = null;
    final process = _process;
    _process = null;
    process?.kill();
    if (process != null) {
      // A child that ignores SIGTERM must not outlive the mini app.
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 500), () {
          try {
            process.kill(ProcessSignal.sigkill);
          } on Object {
            // Already gone.
          }
        }),
      );
    }
    if (!_events.isClosed) await _events.close();
  }
}

class _AcpClient extends Client {
  _AcpClient(this.session);

  final AcpSession session;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<void> sessionUpdate(SessionNotification params) async {
    if (session._disposed || session._events.isClosed) return;
    final metaMessages = extractA2uiMessages(params.meta?['a2ui']);
    if (metaMessages != null) {
      session._emit(AcpA2ui(metaMessages));
    }

    final update = params.update;
    if (update is AgentMessageChunkSessionUpdate) {
      final content = update.content;
      if (content is TextContentBlock) {
        final a2ui = extractA2uiMessages(content.text);
        if (a2ui != null) {
          session._emit(AcpA2ui(a2ui));
        } else {
          session._emit(AcpTextChunk(content.text));
        }
      } else if (content is ImageContentBlock) {
        session._emit(
          AcpImage(
            data: content.data,
            mimeType: content.mimeType,
            uri: content.uri,
          ),
        );
      } else if (content is ResourceLinkContentBlock) {
        session._emit(
          AcpResource(
            name: content.name,
            uri: content.uri,
            mimeType: content.mimeType,
            description: content.description,
            size: content.size,
          ),
        );
      }
    } else if (update is UserMessageChunkSessionUpdate) {
      final content = update.content;
      if (content is TextContentBlock && content.text.trim().isNotEmpty) {
        session._emit(AcpUserText(content.text));
      }
    } else if (update is AgentThoughtChunkSessionUpdate) {
      final content = update.content;
      if (content is TextContentBlock) {
        session._emit(AcpThoughtChunk(content.text));
      }
    } else if (update is ToolCallSessionUpdate) {
      session._emit(
        _toolCall(
          toolCallId: update.toolCallId,
          title: update.title,
          status: update.status?.name ?? '',
          kind: update.kind?.name,
          rawInput: update.rawInput,
          rawOutput: update.rawOutput,
          content: update.content,
          contentProvided: update.content != null,
        ),
      );
    } else if (update is ToolCallUpdateSessionUpdate) {
      session._emit(
        _toolCall(
          toolCallId: update.toolCallId,
          title: update.title ?? update.name ?? '',
          status: update.status?.name ?? '',
          kind: update.kind?.name,
          rawInput: update.rawInput,
          rawOutput: update.rawOutput,
          content: update.content,
          partial: true,
          contentProvided: update.content != null,
        ),
      );
    } else if (update is PlanSessionUpdate) {
      session._emit(
        AcpPlan([
          for (final entry in update.entries)
            AcpPlanEntry(
              content: entry.content,
              status: entry.status.name,
              priority: entry.priority.name,
            ),
        ]),
      );
    } else if (update is UsageUpdate) {
      session._emit(AcpUsage(used: update.used, size: update.size));
    } else if (update is ConfigOptionUpdate) {
      // The whole list again: what was shown before is replaced.
      session._configOptions = update.configOptions;
      session._saySettings();
    } else if (update is CurrentModeUpdateSessionUpdate) {
      session._currentModeId = update.currentModeId;
      session._saySettings();
    } else if (update is UnknownSessionUpdate) {
      session._onUnknownUpdate(update.rawJson);
    }
  }

  static AcpToolCall _toolCall({
    required String toolCallId,
    required String title,
    required String status,
    required String? kind,
    required Object? rawInput,
    required Object? rawOutput,
    required List<ToolCallContent>? content,
    bool partial = false,
    bool contentProvided = false,
  }) {
    final diffs = <AcpDiff>[];
    final texts = <String>[];
    final images = <AcpImage>[];
    final resources = <AcpResource>[];
    for (final item in content ?? const <ToolCallContent>[]) {
      if (item is DiffToolCallContent) {
        diffs.add(
          AcpDiff(
            path: item.path,
            oldText: item.oldText,
            newText: item.newText,
          ),
        );
      } else if (item is ContentToolCallContent) {
        final block = item.content;
        if (block is TextContentBlock) {
          texts.add(block.text);
        } else if (block is ImageContentBlock) {
          images.add(
            AcpImage(
              data: block.data,
              mimeType: block.mimeType,
              uri: block.uri,
            ),
          );
        } else if (block is ResourceLinkContentBlock) {
          resources.add(
            AcpResource(
              name: block.name,
              uri: block.uri,
              mimeType: block.mimeType,
              description: block.description,
              size: block.size,
            ),
          );
        }
      }
    }
    return AcpToolCall(
      toolCallId: toolCallId,
      title: title,
      status: status,
      kind: kind,
      rawInput: rawInput,
      rawOutput: rawOutput,
      diffs: diffs,
      texts: texts,
      images: images,
      resources: resources,
      partial: partial,
      contentProvided: contentProvided,
    );
  }

  @override
  Future<RequestPermissionResponse> requestPermission(
    RequestPermissionRequest params,
  ) async {
    if (session._disposed ||
        session._events.isClosed ||
        params.options.isEmpty) {
      return RequestPermissionResponse(outcome: CancelledOutcome());
    }
    final requestId = 'perm-${session._permissionSeq++}';
    final completer = Completer<RequestPermissionResponse>();
    session._pendingPermissions[requestId] = completer;
    session._emit(
      AcpPermissionRequest(
        id: requestId,
        toolName: params.toolCall.title ?? AppStrings.current.t('acp.tool'),
        options: [
          for (final option in params.options)
            AcpPermissionOption(
              id: option.optionId,
              name: option.name,
              kind: option.kind.name,
            ),
        ],
      ),
    );
    final response = await completer.future;
    session._pendingPermissions.remove(requestId);
    return response;
  }
}
