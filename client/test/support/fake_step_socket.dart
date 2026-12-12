import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The StepCode end of a WebSocket, for tests. [sent] holds every frame the
/// client wrote, decoded; [receive] hands the client one.
class FakeStepSocket implements WebSocket {
  final _incoming = StreamController<String>();
  int _events = 0;

  /// Decoded frames the client wrote, in order.
  final List<Map<String, dynamic>> sent = [];

  /// Called with each frame as the client writes it.
  void Function(Map<String, dynamic> frame)? onSend;

  bool closed = false;

  /// Which model the host says is in effect when asked without a turn; set
  /// it before [answerInitialize].
  String? announced;

  /// With [answerInitialize] told to hold it: the request of the query that
  /// says what is in effect, for the test to answer once it listens.
  String? announcement;

  /// As the SDK host reports it: an MCP server that cannot start.
  static const missingServer =
      "MCP server 'pencil' cannot start: /gone/mcp-server does not exist.";

  void receive(Map<String, dynamic> frame) {
    if (!_incoming.isClosed) _incoming.add(jsonEncode(frame));
  }

  /// Hands the client text that is not a frame of the protocol.
  void receiveRaw(String text) {
    if (!_incoming.isClosed) _incoming.add(text);
  }

  /// Reports [notices] first and then answers `initialize`, which is what the
  /// SDK host does when one of its MCP servers could not start. It then
  /// answers the question of which models there are with [models], said as
  /// the list itself, which is none unless a test says otherwise; null leaves
  /// the question open. It answers the query that only says what is in effect
  /// with [announced], or holds that answer when [holdAnnouncement] is set.
  void answerInitialize({
    List<String> notices = const [missingServer],
    List<Map<String, dynamic>>? models = const [],
    bool holdAnnouncement = false,
  }) {
    onSend = (frame) {
      if (frame['method'] == 'runtime.supported_models' && models != null) {
        respond(frame['id'] as String, models);
        return;
      }
      if (frame['method'] == 'query.start') {
        final id = frame['id'] as String;
        if (holdAnnouncement) {
          announcement = id;
        } else {
          answerAnnouncement(id, model: announced);
        }
        return;
      }
      if (frame['method'] != 'initialize') return;
      for (final notice in notices) {
        receive({
          'protocol': 'step-agent-sdk',
          'version': 1,
          'kind': 'event',
          'id': 'evt_${_events += 1}',
          'method': 'user_notification',
          'payload': {'message': notice, 'type': 'warning'},
        });
      }
      respond(frame['id'] as String, {
        'protocolVersion': 1,
        'agent': {'name': 'StepCode', 'version': '0.1.8'},
      });
    };
  }

  /// Answers the request [replyTo] with [payload].
  void respond(String replyTo, Object? payload) {
    receive({
      'protocol': 'step-agent-sdk',
      'version': 1,
      'kind': 'response',
      'id': 'res_$replyTo',
      'replyTo': replyTo,
      'payload': payload,
    });
  }

  /// Answers the query started without a prompt [request] as the host does:
  /// it opens, saying which [model] and [session] are in effect, and ends at
  /// once. Without a session it names none, so nothing of the test's changes.
  void answerAnnouncement(String request, {String? model, String? session}) {
    respond(request, {'queryId': 'q_0', 'sessionId': ?session});
    message('q_0', {
      'type': 'system',
      'subtype': 'init',
      'session_id': ?session,
      'model': ?model,
      'permissionMode': 'default',
    });
    message('q_0', {
      'type': 'result',
      'subtype': 'success',
      'is_error': false,
      'num_turns': 0,
      'result': '',
    });
  }

  /// Answers the request [replyTo] with the host's refusal.
  void refuse(String replyTo, String code, String message) {
    receive({
      'protocol': 'step-agent-sdk',
      'version': 1,
      'kind': 'response',
      'id': 'res_$replyTo',
      'replyTo': replyTo,
      'error': {'code': code, 'message': message},
    });
  }

  /// Says [message] as part of the turn [query], as the host does.
  void message(String query, Map<String, dynamic> message) {
    receive({
      'protocol': 'step-agent-sdk',
      'version': 1,
      'kind': 'event',
      'id': 'evt_${_events += 1}',
      'queryId': query,
      'method': 'query.message',
      'payload': {'message': message},
    });
  }

  @override
  void add(dynamic data) {
    final frame = jsonDecode(data as String) as Map<String, dynamic>;
    sent.add(frame);
    onSend?.call(frame);
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    closed = true;
    if (!_incoming.isClosed) await _incoming.close();
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _incoming.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  // Nothing else of a socket is needed by StepSession.
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
