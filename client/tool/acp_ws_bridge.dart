#!/usr/bin/env dart

// Exposes a stdio ACP agent over a WebSocket so phones on the same LAN can
// connect with the shell's "Remote ACP" transport.
//
// Usage:
//   dart run tool/acp_ws_bridge.dart --port 8788 -- dsh --profile acp
//   dart run tool/acp_ws_bridge.dart --host 0.0.0.0 --port 8788 -- dsh --profile acp
//
// Each WebSocket client gets its own agent process, so sessions stay isolated.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _usage = '''
ACP WebSocket bridge

  dart run tool/acp_ws_bridge.dart [options] -- <agent command...>

Options:
  --host <host>   Bind address (default 127.0.0.1)
  --port <port>   Port (default 8788)
  --path <path>   WebSocket path (default /acp)
  --cwd <path>    Workspace sent to session/new (default: current directory)
  --dsh           Use the installed dsh ACP profile (needs Node >= 24)
  --help          Show this help

Examples:
  dart run tool/acp_ws_bridge.dart --dsh
  dart run tool/acp_ws_bridge.dart --host 0.0.0.0 --port 8788 --dsh
  dart run tool/acp_ws_bridge.dart -- <agent command...>

The bridge has no authentication. Keep the default loopback bind unless the
phone is on a network you trust.
''';

Future<void> main(List<String> args) async {
  var host = '127.0.0.1';
  var port = 8788;
  var path = '/acp';
  var cwd = Directory.current.path;
  var useDsh = false;
  final command = <String>[];

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--') {
      command.addAll(args.skip(i + 1));
      break;
    }
    switch (arg) {
      case '--host':
        host = args[++i];
      case '--port':
        port = int.parse(args[++i]);
      case '--path':
        path = args[++i];
      case '--cwd':
        cwd = args[++i];
      case '--dsh':
        useDsh = true;
      case '-h':
      case '--help':
        stdout.writeln(_usage);
        return;
      default:
        command.add(arg);
    }
  }

  if (useDsh) {
    if (command.isNotEmpty) {
      stderr.writeln('Use either --dsh or an explicit command, not both.');
      exit(64);
    }
    try {
      command.addAll(await _resolveDshCommand());
    } on Object catch (error) {
      stderr.writeln('$error');
      exit(66);
    }
  }

  if (command.isEmpty) {
    stderr.writeln('No agent command. Pass --dsh or a command after --.');
    stdout.writeln(_usage);
    exit(64);
  }

  final server = await HttpServer.bind(host, port);
  stdout.writeln('ACP bridge listening on ws://$host:$port$path');
  stdout.writeln('agent: ${command.join(' ')}');
  stdout.writeln('workspace: $cwd');
  if (host != '127.0.0.1' && host != 'localhost') {
    stdout.writeln('warning: bound to $host, this endpoint has no auth');
  }

  await for (final request in server) {
    if (request.uri.path == '/health') {
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'ok': true, 'agent': command.join(' ')}));
      await request.response.close();
      continue;
    }
    if (request.uri.path != path ||
        !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      continue;
    }
    final socket = await WebSocketTransformer.upgrade(request);
    unawaited(_BridgeSession(command, socket, cwd).run());
  }
}

int _nodeMajor(String version) {
  final match = RegExp(r'v?(\d+)\.').firstMatch(version);
  return int.tryParse(match?.group(1) ?? '') ?? 0;
}

Future<List<String>> _resolveDshCommand() async {
  final home = Platform.environment['HOME'];
  if (home == null) {
    throw StateError('HOME is not set, cannot locate dsh.');
  }

  final nvm = Directory('$home/.nvm/versions/node');
  if (await nvm.exists()) {
    final entries = await nvm
        .list()
        .where((entity) => entity is Directory)
        .cast<Directory>()
        .toList();
    entries.sort((a, b) {
      final aName = a.path.split(Platform.pathSeparator).last;
      final bName = b.path.split(Platform.pathSeparator).last;
      return _nodeMajor(bName).compareTo(_nodeMajor(aName));
    });
    for (final entry in entries) {
      final name = entry.path.split(Platform.pathSeparator).last;
      if (_nodeMajor(name) < 24) continue;
      final node = File('${entry.path}/bin/node');
      final bin = File(
        '${entry.path}/lib/node_modules/@deepseek-ai/dsh/lib/bin.js',
      );
      if (await node.exists() && await bin.exists()) {
        return [node.path, bin.path, '--profile', 'acp'];
      }
    }
  }

  for (final prefix in const [
    '/opt/homebrew/lib/node_modules',
    '/usr/local/lib/node_modules',
  ]) {
    final bin = File('$prefix/@deepseek-ai/dsh/lib/bin.js');
    if (!await bin.exists()) continue;
    final which = await Process.run('which', ['node']);
    final node = which.exitCode == 0 ? (which.stdout as String).trim() : '';
    if (node.isEmpty) continue;
    final version = await Process.run(node, ['--version']);
    if (_nodeMajor((version.stdout as String).trim()) >= 24) {
      return [node, bin.path, '--profile', 'acp'];
    }
  }

  throw StateError(
    'No dsh with Node >= 24 found. Pass an explicit command after -- instead.',
  );
}

class _BridgeSession {
  _BridgeSession(this.command, this.socket, this.cwd);

  final List<String> command;
  final WebSocket socket;
  final String cwd;
  Process? _process;
  bool _closed = false;

  Future<void> run() async {
    late final Process process;
    try {
      process = await Process.start(
        command.first,
        command.sublist(1),
        environment: Platform.environment,
      );
    } on Object catch (error) {
      _log('spawn failed: $error');
      await socket.close(WebSocketStatus.internalServerError, '$error');
      return;
    }
    _process = process;
    _log('client connected: ${socket.hashCode} pid=${process.pid}');

    final stdoutLines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    unawaited(
      stdoutLines
          .forEach((line) {
            if (_closed || line.isEmpty) return;
            socket.add(line);
          })
          .catchError((Object error) {
            _log('stdout pipe error: $error');
          }),
    );

    unawaited(
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .forEach((line) => _log('agent stderr: $line'))
          .catchError((Object _) {}),
    );

    unawaited(
      socket
          .listen(
            (data) {
              if (data is! String) return;
              final line = data.trim();
              if (line.isEmpty) return;
              _forwardToAgent(line);
            },
            onDone: () {
              _log('client disconnected: ${socket.hashCode}');
              unawaited(_shutdown());
            },
            onError: (Object error) {
              _log('client error: $error');
              unawaited(_shutdown());
            },
            cancelOnError: true,
          )
          .asFuture<void>()
          .catchError((Object _) {}),
    );

    final exitCode = await process.exitCode;
    _log('agent exited: $exitCode');
    await _closeSocket();
    unawaited(_shutdown());
  }

  /// The agent runs on this host, so `session/new` must use the host
  /// workspace instead of the path the phone sends.
  void _forwardToAgent(String line) {
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map<String, dynamic> &&
          decoded['method'] == 'session/new' &&
          decoded['params'] is Map) {
        final params = (decoded['params'] as Map).cast<String, dynamic>();
        params['cwd'] = cwd;
        _log('session/new cwd -> $cwd');
        _process?.stdin.writeln(jsonEncode(decoded));
        return;
      }
    } on FormatException {
      // Not JSON, forward unchanged.
    }
    _process?.stdin.writeln(line);
  }

  Future<void> _shutdown() async {
    if (_closed) return;
    _closed = true;
    final process = _process;
    if (process != null) {
      try {
        await process.stdin.close();
      } on Object {
        // Already closed.
      }
      // Give the agent a moment to exit cleanly before terminating it.
      await Future<void>.delayed(const Duration(milliseconds: 150));
      process.kill();
    }
    await _closeSocket();
  }

  Future<void> _closeSocket() async {
    try {
      await socket.close();
    } on Object {
      // Already closed.
    }
  }

  void _log(String message) {
    stdout.writeln('[${DateTime.now().toIso8601String()}] $message');
  }
}
