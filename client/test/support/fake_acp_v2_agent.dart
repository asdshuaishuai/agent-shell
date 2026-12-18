import 'dart:async';

import 'package:acp_dart/acp_dart.dart';

/// Raw v2 peer for contract tests. The typed v1 fake cannot model v2 message
/// upserts, prompt ACKs or Agent-owned terminals, so this one speaks JSON-RPC
/// directly through the same [Connection] used by the client.
class FakeAcpV2Agent {
  FakeAcpV2Agent._(this._toAgent, this._toClient);

  static (FakeAcpV2Agent, AcpStream) pair() {
    final toAgent = StreamController<Map<String, dynamic>>();
    final toClient = StreamController<Map<String, dynamic>>();
    final agent = FakeAcpV2Agent._(toAgent, toClient);
    agent.connection = Connection(
      (method, params) => agent._onRequest(method, params),
      agent._onNotification,
      AcpStream(readable: toAgent.stream, writable: toClient),
    );
    return (agent, AcpStream(readable: toClient.stream, writable: toAgent));
  }

  late final Connection connection;
  final StreamController<Map<String, dynamic>> _toAgent;
  final StreamController<Map<String, dynamic>> _toClient;

  int negotiatedVersion = 2;
  String sessionId = 'v2-session';
  Map<String, dynamic> opening = const {'sessionId': 'v2-session'};
  Map<String, dynamic> initializeExtra = const {};
  Object? initializeFailure;
  Map<String, dynamic> listResponse = const {'sessions': <Object>[]};
  Map<String, dynamic>? authStatusResponse;
  Future<void> Function()? beforeNewSessionReply;
  Future<void> Function()? beforeResumeReply;
  Future<Map<String, dynamic>> Function(Map<String, dynamic> params)? onPrompt;

  final List<({String method, Map<String, dynamic> params})> calls = [];
  final List<Map<String, dynamic>> notifications = [];
  final List<Map<String, dynamic>> permissionRequests = [];

  Future<Object?> _onRequest(String method, dynamic params) async {
    final raw = params is Map
        ? Map<String, dynamic>.from(params)
        : const <String, dynamic>{};
    calls.add((method: method, params: raw));
    switch (method) {
      case 'initialize':
        if (initializeFailure != null) throw initializeFailure!;
        return {
          'protocolVersion': negotiatedVersion,
          'info': {'name': 'fake-v2', 'version': '1.0.0'},
          'capabilities': {'session': <String, dynamic>{}},
          ...initializeExtra,
        };
      case 'session/new':
        await beforeNewSessionReply?.call();
        return opening;
      case 'session/resume':
        await beforeResumeReply?.call();
        return const <String, dynamic>{};
      case 'session/prompt':
        return onPrompt == null ? {'messageId': 'msg-1'} : await onPrompt!(raw);
      case 'session/list':
        return listResponse;
      case 'session/set_config_option':
        final options = _configOptions(raw['sessionId'] as String? ?? '');
        return {'configOptions': options};
      case 'auth/status':
        return authStatusResponse ?? {'state': 'not_required'};
      case 'session/close':
      case 'auth/login':
      case 'auth/logout':
      case 'tool_call/cancel':
      case 'terminal/cancel':
        return const <String, dynamic>{};
      default:
        throw RequestError.methodNotFound(method);
    }
  }

  Future<void> _onNotification(String method, dynamic params) async {
    final raw = params is Map
        ? Map<String, dynamic>.from(params)
        : const <String, dynamic>{};
    notifications.add({'method': method, 'params': raw});
  }

  List<Map<String, dynamic>> _configOptions(String sessionId) {
    final openingOptions = opening['configOptions'];
    if (openingOptions is! List) return const [];
    final change = calls.last.params;
    return [
      for (final raw in openingOptions)
        if (raw is Map)
          if (raw['configId'] == change['configId'])
            {
              ...Map<String, dynamic>.from(raw),
              'currentValue': change['value'] ?? raw['currentValue'],
            }
          else
            Map<String, dynamic>.from(raw),
    ];
  }

  Future<void> sendUpdate(String sessionId, Map<String, dynamic> update) =>
      connection.sendNotification('session/update', {
        'sessionId': sessionId,
        'update': update,
      });

  Future<Map<String, dynamic>> requestPermission(
    Map<String, dynamic> params,
  ) async {
    permissionRequests.add(params);
    return connection.sendRequest<Map<String, dynamic>>(
      'session/request_permission',
      params,
    );
  }

  Future<void> cancelIncomingRequest(Object requestId) => connection
      .sendNotification(r'$/cancel_request', {'requestId': requestId});

  Future<void> close() async {
    await _toClient.close();
    await _toAgent.close();
  }
}
