import 'dart:async';

import 'package:flutter/foundation.dart';

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:iroh_flutter/iroh_flutter.dart';

import '../l10n/app_strings.dart';

enum TetherStatus { idle, connecting, connected, disconnected, failed }

class TetherApproval {
  const TetherApproval({
    required this.id,
    required this.toolName,
    required this.reason,
  });

  final String id;
  final String toolName;
  final String reason;
}

class TetherException implements Exception {
  const TetherException(this.message);

  final String message;

  @override
  String toString() => message;
}

class TetherPairing {
  const TetherPairing({required this.endpointId, this.code});

  final String endpointId;
  final String? code;

  /// Parses the pairing string printed by the dsh plugin: `endpointId#123456`.
  /// A bare endpoint id is accepted for an already-paired device.
  static TetherPairing parse(String raw) {
    final value = raw.trim();
    if (value.isEmpty) {
      throw TetherException(AppStrings.current.t('tether.emptyPairing'));
    }
    final hash = value.lastIndexOf('#');
    if (hash == -1) {
      return TetherPairing(endpointId: value);
    }
    final endpointId = value.substring(0, hash).trim();
    final code = value.substring(hash + 1).trim();
    if (endpointId.isEmpty) {
      throw TetherException(AppStrings.current.t('tether.missingHost'));
    }
    if (code.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(code)) {
      throw TetherException(AppStrings.current.t('tether.badCode'));
    }
    return TetherPairing(
      endpointId: endpointId,
      code: code.isEmpty ? null : code,
    );
  }
}

/// Minimal Dart implementation of the phone side of `dsh-tether/0`.
///
/// The transport is generic: one JSON-lines control bi-stream plus one raw TCP
/// stream per proxied connection. The host rewrites the dsh web auth cookie; the
/// phone only speaks plain HTTP to the local proxy.
class TetherClient {
  static const _alpn = 'dsh-tether/0';
  static const _maxControlLine = 64 * 1024;

  Endpoint? _endpoint;
  Connection? _connection;
  ServerSocket? _proxyServer;
  EndpointId? _peerId;
  bool _disposed = false;

  final Set<Socket> _sockets = {};
  final StreamController<TetherStatus> _statuses =
      StreamController<TetherStatus>.broadcast();
  final StreamController<TetherApproval> _approvals =
      StreamController<TetherApproval>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();

  Stream<TetherStatus> get statuses => _statuses.stream;
  Stream<TetherApproval> get approvals => _approvals.stream;
  Stream<String> get errors => _errors.stream;

  int? proxyPort;
  TetherStatus status = TetherStatus.idle;
  String? lastError;

  /// Per-run secret for the loopback proxy.
  ///
  /// The tunnel itself is iroh QUIC (encrypted), but the local HTTP hop is not:
  /// without a gate any local process could reuse the injected host session.
  /// The first navigation carries the token in the path; the proxy turns it
  /// into an HttpOnly cookie so absolute URLs and subresources keep working.
  String? _proxyToken;
  final Random _random = Random.secure();

  String? get proxyUrl {
    final port = proxyPort;
    final token = _proxyToken;
    if (port == null || token == null) return null;
    return 'http://${InternetAddress.loopbackIPv4.address}:$port/$token/';
  }

  String _newProxyToken() {
    final bytes = List<int>.generate(24, (_) => _random.nextInt(256));
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> start({
    required String pairingString,
    required String deviceName,
    required String identityPath,
  }) async {
    if (status != TetherStatus.idle && status != TetherStatus.failed) {
      throw TetherException(AppStrings.current.t('tether.alreadyStarted'));
    }
    _disposed = false;
    _setStatus(TetherStatus.connecting);
    lastError = null;

    try {
      await Iroh.init();
      if (_disposed) return;
      final pairing = TetherPairing.parse(pairingString);
      _peerId = _parseEndpointId(pairing.endpointId);

      final secret = await _loadOrCreateSecret(identityPath);
      if (_disposed) return;
      _endpoint = await Endpoint.bind(secretKey: secret);
      if (_disposed) return;
      _connection = await _endpoint!.connect(
        EndpointAddr(_peerId!),
        _alpn.codeUnits,
      );
      if (_disposed) return;

      final (send, recv) = await _connection!.openBi();
      if (_disposed) return;
      final lines = _LineBuffer();

      if (pairing.code != null) {
        await _writeJson(send, {
          'type': 'pair',
          'code': pairing.code,
          'name': deviceName,
        });
        final response = await lines
            .readLine(recv)
            .timeout(const Duration(seconds: 20));
        if (response == null) {
          throw TetherException(AppStrings.current.t('tether.hostClosed'));
        }
        final message = jsonDecode(response);
        if (message is! Map) {
          throw TetherException(AppStrings.current.t('tether.badReply'));
        }
        final type = message['type'];
        if (type == 'pair-fail') {
          throw TetherException(
            _pairFailText(message['reason']?.toString() ?? 'unknown'),
          );
        }
        if (type != 'pair-ok') {
          throw TetherException(AppStrings.current.t('tether.badReply'));
        }
      } else {
        await _writeJson(send, {'type': 'hello', 'name': deviceName});
      }

      if (_disposed) return;
      _readControl(recv, lines);
      await _startProxy(_connection!);
      if (_disposed) return;
      _setStatus(TetherStatus.connected);
    } on Object catch (error) {
      lastError = error.toString();
      _setStatus(TetherStatus.failed);
      await stop(silent: true);
      rethrow;
    }
  }

  void _readControl(RecvStream recv, _LineBuffer lines) {
    unawaited(() async {
      try {
        while (!_disposed) {
          final line = await lines.readLine(recv);
          if (line == null) break;
          final decoded = jsonDecode(line);
          if (decoded is! Map) continue;
          final message = decoded.cast<String, dynamic>();
          switch (message['type']) {
            case 'approval':
              _approvals.add(
                TetherApproval(
                  id: message['id']?.toString() ?? '',
                  toolName:
                      message['tool_name']?.toString() ??
                      AppStrings.current.t('acp.tool'),
                  reason: message['reason']?.toString() ?? '',
                ),
              );
            case 'approval-cancel':
              break;
            case 'pair-ok':
              break;
            case 'pair-fail':
              _errors.add(
                _pairFailText(message['reason']?.toString() ?? 'unknown'),
              );
          }
        }
      } on Object catch (error) {
        if (!_disposed) {
          _errors.add(
            AppStrings.current.t(
              'tether.controlClosed',
              args: {'error': error},
            ),
          );
        }
      } finally {
        if (!_disposed) _setStatus(TetherStatus.disconnected);
      }
    }());
  }

  Future<void> _startProxy(Connection connection) async {
    // An ephemeral port keeps the proxy out of reach of blind local scans.
    _proxyToken = _newProxyToken();
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _proxyServer = server;
    proxyPort = server.port;

    server.listen(
      (socket) {
        if (_disposed || _sockets.length >= 16) {
          socket.destroy();
          return;
        }
        _sockets.add(socket);
        unawaited(_handleProxySocket(connection, socket));
      },
      onError: (Object error) {
        if (!_disposed) {
          _errors.add(
            AppStrings.current.t('tether.listenFailed', args: {'error': error}),
          );
        }
      },
    );
  }

  /// The cookies a request carries minus `as_proxy`, the one the local proxy
  /// adds for itself.
  @visibleForTesting
  static String withoutProxyCookie(String cookieHeader) => cookieHeader
      .split(';')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty && !part.startsWith('as_proxy='))
      .join('; ');

  int? _headerEnd(List<int> bytes) {
    for (var i = 3; i < bytes.length; i++) {
      if (bytes[i - 3] == 13 &&
          bytes[i - 2] == 10 &&
          bytes[i - 1] == 13 &&
          bytes[i] == 10) {
        return i - 3;
      }
    }
    return null;
  }

  Future<void> _denyProxy(Socket socket, int status, String reason) async {
    final body = jsonEncode({'ok': false, 'error': reason});
    final head =
        'HTTP/1.1 $status ${status == 403 ? 'Forbidden' : 'Bad Request'}\r\n'
        'content-type: application/json\r\n'
        'content-length: ${utf8.encode(body).length}\r\n'
        'connection: close\r\n\r\n';
    try {
      socket.add(utf8.encode(head + body));
      await socket.flush();
    } on Object {
      // Client already gone.
    }
    socket.destroy();
  }

  Future<void> _handleProxySocket(Connection connection, Socket socket) async {
    final token = _proxyToken;
    if (token == null) {
      socket.destroy();
      return;
    }
    SendStream? send;
    final iterator = StreamIterator<List<int>>(socket);
    try {
      final headBuffer = BytesBuilder(copy: false);
      int? end;
      while (await iterator.moveNext().timeout(const Duration(seconds: 10))) {
        headBuffer.add(iterator.current);
        final bytes = headBuffer.toBytes();
        end = _headerEnd(bytes);
        if (end != null) break;
        if (headBuffer.length > 64 * 1024) {
          await _denyProxy(socket, 400, 'request head too large');
          return;
        }
      }
      if (end == null) return;

      final headBytes = headBuffer.takeBytes();
      final head = latin1.decode(headBytes.sublist(0, end));
      final leftover = headBytes.sublist(end + 4);
      final lines = head.split('\r\n');
      final request = lines.isEmpty ? const <String>[] : lines.first.split(' ');
      if (request.length < 3) {
        await _denyProxy(socket, 400, 'malformed request');
        return;
      }
      final method = request[0];
      final rawPath = request[1];
      final version = request[2];

      String? cookie;
      String? origin;
      // The proxy token only gates this phone's loopback hop. The remote
      // host must never see it, so it is dropped from the forwarded headers.
      final forwarded = <String>[];
      for (final line in lines.skip(1)) {
        final lower = line.toLowerCase();
        if (lower.startsWith('cookie:')) {
          cookie = line.substring(7).trim();
          final kept = withoutProxyCookie(cookie);
          if (kept.isNotEmpty) forwarded.add('Cookie: $kept');
          continue;
        }
        if (lower.startsWith('origin:')) origin = line.substring(7).trim();
        forwarded.add(line);
      }

      final expectedOrigin =
          'http://${InternetAddress.loopbackIPv4.address}:$proxyPort';
      if (origin != null && origin != expectedOrigin) {
        await _denyProxy(socket, 403, 'origin not allowed');
        return;
      }

      final prefix = '/$token';
      final hasCookie =
          cookie != null &&
          cookie
              .split(';')
              .map((part) => part.trim())
              .contains('as_proxy=$token');
      final String path;
      if (rawPath == prefix ||
          rawPath.startsWith('$prefix/') ||
          rawPath.startsWith('$prefix?')) {
        final tail = rawPath.substring(prefix.length);
        path = tail.isEmpty
            ? '/'
            : tail.startsWith('?')
            ? '/$tail'
            : tail;
      } else if (hasCookie) {
        path = rawPath;
      } else {
        await _denyProxy(socket, 403, 'missing proxy token');
        return;
      }

      final (streamSend, streamRecv) = await connection.openBi();
      send = streamSend;
      await _writeJson(streamSend, {'type': 'proxy'});
      final rewritten =
          '$method $path $version\r\n'
          '${forwarded.join('\r\n')}\r\n\r\n';
      await streamSend.writeAll(utf8.encode(rewritten));
      if (leftover.isNotEmpty) await streamSend.writeAll(leftover);

      final upstream = () async {
        while (await iterator.moveNext()) {
          await streamSend.writeAll(iterator.current);
        }
        await streamSend.finish();
      }();

      final downstream = () async {
        var injected = false;
        final pending = BytesBuilder(copy: false);
        while (true) {
          final chunk = await streamRecv.read(64 * 1024);
          if (chunk == null) break;
          if (injected) {
            socket.add(chunk);
            await socket.flush();
            continue;
          }
          pending.add(chunk);
          final bytes = pending.toBytes();
          final headerEnd = _headerEnd(bytes);
          if (headerEnd == null) {
            if (pending.length > 64 * 1024) {
              // Not an HTTP response we can rewrite; pass it through.
              socket.add(bytes);
              await socket.flush();
              pending.clear();
              injected = true;
            }
            continue;
          }
          final header = latin1.decode(bytes.sublist(0, headerEnd));
          final body = bytes.sublist(headerEnd + 4);
          final alreadySet = header.toLowerCase().contains(
            'set-cookie: as_proxy=',
          );
          final extra = alreadySet
              ? ''
              : 'Set-Cookie: as_proxy=$token; Path=/; HttpOnly; SameSite=Strict\r\n';
          socket.add(latin1.encode('$header\r\n$extra\r\n'));
          if (body.isNotEmpty) socket.add(body);
          await socket.flush();
          pending.clear();
          injected = true;
        }
        await socket.close();
      }();

      await Future.wait([upstream, downstream]);
    } on Object catch (error) {
      if (!_disposed) {
        _errors.add(
          AppStrings.current.t('tether.proxyFailed', args: {'error': error}),
        );
      }
    } finally {
      await iterator.cancel();
      _sockets.remove(socket);
      socket.destroy();
      try {
        await send?.reset(0);
      } on Object {
        // The peer may already have closed the stream.
      }
    }
  }

  Future<void> stop({bool silent = false}) async {
    if (_disposed) return;
    _disposed = true;

    await _proxyServer?.close();
    _proxyServer = null;
    proxyPort = null;

    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
    _sockets.clear();

    _connection?.close(errorCode: 0, reason: utf8.encode('bye'));
    _connection = null;

    try {
      await _endpoint?.close();
    } on Object {
      // Closing an endpoint that already failed is harmless.
    }
    _endpoint = null;

    if (!silent) _setStatus(TetherStatus.disconnected);
  }

  Future<void> dispose() async {
    await stop(silent: true);
    await _statuses.close();
    await _approvals.close();
    await _errors.close();
  }

  void _setStatus(TetherStatus next) {
    status = next;
    if (!_statuses.isClosed) _statuses.add(next);
  }

  Future<void> _writeJson(SendStream send, Map<String, Object?> message) =>
      send.writeAll(utf8.encode('${jsonEncode(message)}\n'));

  static EndpointId _parseEndpointId(String value) {
    try {
      return PublicKey.fromZ32(value);
    } on Object {
      // Fall through to hex.
    }
    try {
      return PublicKey.fromHex(value);
    } on Object {
      throw TetherException(AppStrings.current.t('tether.hostInvalid'));
    }
  }

  static Future<SecretKey> _loadOrCreateSecret(String path) async {
    final file = File(path);
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      if (bytes.length == SecretKey.lengthBytes) {
        return SecretKey.fromBytes(bytes);
      }
    }
    final secret = SecretKey.generate();
    await file.parent.create(recursive: true);
    await file.writeAsBytes(secret.toBytes(), flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', path]);
      } on Object {
        // Best effort; the file is inside the app support directory.
      }
    }
    return secret;
  }

  static String _pairFailText(String reason) => switch (reason) {
    'bad-code' => AppStrings.current.t('tether.reasonBadCode'),
    'expired' => AppStrings.current.t('tether.reasonExpired'),
    'no-window' => AppStrings.current.t('tether.reasonNoWindow'),
    'too-many-attempts' => AppStrings.current.t('tether.reasonTooMany'),
    _ => reason,
  };
}

class _LineBuffer {
  final List<int> _buffer = [];

  Future<String?> readLine(RecvStream recv) async {
    while (true) {
      final newline = _buffer.indexOf(10);
      if (newline >= 0) {
        final line = utf8.decode(_buffer.sublist(0, newline));
        _buffer.removeRange(0, newline + 1);
        return line;
      }
      final chunk = await recv.read(4096);
      if (chunk == null) return null;
      _buffer.addAll(chunk);
      if (_buffer.length > TetherClient._maxControlLine) {
        throw TetherException(AppStrings.current.t('tether.controlTooLong'));
      }
    }
  }
}
