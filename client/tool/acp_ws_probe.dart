#!/usr/bin/env dart

// Minimal ACP-over-WebSocket probe used to verify a bridge without Flutter.
//
//   dart run tool/acp_ws_probe.dart ws://127.0.0.1:8788/acp
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final url = args.isEmpty ? 'ws://127.0.0.1:8788/acp' : args.first;
  final socket = await WebSocket.connect(url);
  final pending = <int, Completer<Map<String, dynamic>>>{};
  var nextId = 0;

  socket.listen((data) {
    if (data is! String) return;
    final decoded = jsonDecode(data);
    if (decoded is! Map) return;
    final id = decoded['id'];
    if (id is int && pending.containsKey(id)) {
      pending.remove(id)!.complete(decoded.cast<String, dynamic>());
    }
  });

  Future<Map<String, dynamic>> request(
    String method,
    Map<String, dynamic> params,
  ) {
    final id = ++nextId;
    final completer = Completer<Map<String, dynamic>>();
    pending[id] = completer;
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': id,
        'method': method,
        'params': params,
      }),
    );
    return completer.future.timeout(const Duration(seconds: 40));
  }

  final initialized = await request('initialize', {
    'protocolVersion': 1,
    'clientCapabilities': <String, Object?>{},
  });
  stdout.writeln('initialize: ${jsonEncode(initialized['result'])}');

  final session = await request('session/new', {
    'cwd': Directory.current.path,
    'mcpServers': <Object?>[],
  });
  stdout.writeln('session: ${jsonEncode(session['result'])}');

  await socket.close();
}
