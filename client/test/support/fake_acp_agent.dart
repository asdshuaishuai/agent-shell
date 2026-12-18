import 'dart:async';

import 'package:acp_dart/acp_dart.dart';

/// The agent's end of an ACP connection, in memory. A test says what a
/// session may be set to, what the agent refuses, and reads back what the
/// client asked for.
class FakeAcpAgent extends Agent {
  FakeAcpAgent._(this.connection, this._toAgent, this._toClient);

  /// Starts one, with the stream the client's end is to be given.
  static (FakeAcpAgent, AcpStream) pair() {
    final toAgent = StreamController<Map<String, dynamic>>();
    final toClient = StreamController<Map<String, dynamic>>();
    late final FakeAcpAgent agent;
    AgentSideConnection(
      (connection) => agent = FakeAcpAgent._(connection, toAgent, toClient),
      AcpStream(readable: toAgent.stream, writable: toClient),
    );
    return (agent, AcpStream(readable: toClient.stream, writable: toAgent));
  }

  final AgentSideConnection connection;
  final StreamController<Map<String, dynamic>> _toAgent;
  final StreamController<Map<String, dynamic>> _toClient;

  /// What `session/new` says the session may be set to.
  NewSessionResponse opening = NewSessionResponse(sessionId: 'fake-session');

  /// This typed fake models ACP v1. The raw v2 fake lives in its own file.
  int negotiatedVersion = 1;

  /// Runs before the new-session reply, so a test can replay history updates
  /// while the client is still connecting.
  Future<void> Function()? beforeNewSessionReply;

  /// The options of the session as the agent holds them now. A change is
  /// answered with them, as agents that tell of it do.
  late List<SessionConfigOption> options = opening.configOptions ?? const [];

  /// What the agent answers a method with, in place of doing it.
  final Map<String, RequestError> refuse = {};

  /// A method the agent holds before answering, until the test completes it.
  final Map<String, Completer<void>> hold = {};

  /// Every request about the session, as the client sent it.
  final List<({String method, Map<String, dynamic> params})> calls = [];

  /// Closes both ends, as an agent that exits would.
  Future<void> close() async {
    await _toClient.close();
    await _toAgent.close();
  }

  @override
  Future<InitializeResponse> initialize(InitializeRequest params) async =>
      InitializeResponse(
        protocolVersion: negotiatedVersion,
        agentCapabilities: AgentCapabilities(),
      );

  @override
  Future<NewSessionResponse> newSession(NewSessionRequest params) async {
    await beforeNewSessionReply?.call();
    return opening;
  }

  @override
  Future<void> cancel(CancelNotification params) async {}

  @override
  Future<PromptResponse> prompt(PromptRequest params) async =>
      PromptResponse(stopReason: StopReason.endTurn);

  @override
  Future<SetSessionModelResponse?>? setSessionModel(
    SetSessionModelRequest params,
  ) => _answer<SetSessionModelResponse>('session/set_model', params);

  @override
  Future<SetSessionModeResponse?>? setSessionMode(
    SetSessionModeRequest params,
  ) => _answer<SetSessionModeResponse>('session/set_mode', params);

  @override
  Future<SetSessionConfigOptionResponse>? setSessionConfigOption(
    SetSessionConfigOptionRequest params,
  ) => _answer<SetSessionConfigOptionResponse>(
    'session/set_config_option',
    params,
  );

  Future<T> _answer<T>(String method, dynamic params) async {
    final sent = params.toJson() as Map<String, dynamic>;
    calls.add((method: method, params: sent));
    await hold[method]?.future;
    final error = refuse[method];
    if (error != null) throw error;
    switch (method) {
      case 'session/set_model':
        return SetSessionModelResponse() as T;
      case 'session/set_mode':
        return SetSessionModeResponse() as T;
    }
    final change = params as SetSessionConfigOptionRequest;
    options = [
      for (final option in options)
        if (option.id != change.configId)
          option
        else
          SessionConfigOption(
            id: option.id,
            name: option.name,
            type: option.type,
            currentValue: change.value,
            options: option.options,
          ),
    ];
    return SetSessionConfigOptionResponse(configOptions: options) as T;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
