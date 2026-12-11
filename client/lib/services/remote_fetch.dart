import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'transport_security.dart';

/// The only path agent-supplied URLs take to the network.
///
/// Markdown images and mini-app icons come from agent output or from pages an
/// agent linked, so they are treated like any other attacker-controlled URL:
/// plaintext schemes, embedded credentials, loopback and private networks are
/// refused, every redirect hop is checked again, the response is cut at a
/// size cap, and a name is resolved here so the address that is connected to
/// is the address that was checked.
final class RemoteFetch {
  RemoteFetch._();

  static const timeout = Duration(seconds: 10);
  static const maxRedirects = 3;

  /// Small enough that a wall of images cannot pin the CPU or fill the cache.
  static const maxImageBytes = 8 * 1024 * 1024;
  static const _maxCacheEntries = 32;
  static const _maxCacheBytes = 24 * 1024 * 1024;

  static const _userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
      'Mobile/15E148 Safari/604.1 AgentShell/1.0';

  /// Test seam: stands in for the system resolver.
  @visibleForTesting
  static Future<List<InternetAddress>> Function(String host)? debugResolver;

  static final HttpClient _guarded = _createClient();
  // For URLs the user added themselves: an intranet mini app may live on a
  // private address, and its icon is not attacker-supplied.
  static final HttpClient _direct = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..findProxy = ((_) => 'DIRECT');

  static final LinkedHashMap<String, Uint8List> _cache =
      LinkedHashMap<String, Uint8List>();
  static int _cacheBytes = 0;
  static int _inFlight = 0;
  static final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

  static HttpClient _createClient() {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (url, proxyHost, proxyPort) {
      // A proxy would be the one resolving the name, which hides the peer.
      if (proxyHost != null) {
        return Future<ConnectionTask<Socket>>.error(
          SocketException('agent-supplied URLs are fetched directly only'),
        );
      }
      return _connectChecked(url);
    };
    return client;
  }

  /// Resolves [url.host], refuses the request when any answer is private, and
  /// connects to an address from that same answer. Checking a name and then
  /// letting the client resolve it again would leave a rebinding window.
  static Future<ConnectionTask<Socket>> _connectChecked(Uri url) async {
    final resolve = debugResolver ?? InternetAddress.lookup;
    final addresses = await resolve(url.host);
    InternetAddress? target;
    for (final address in addresses) {
      if (TransportSecurity.isPrivateHost(address.address)) {
        throw SocketException(
          'refused a private address',
          address: address,
          osError: OSError('private address', 0),
        );
      }
      target ??= address;
    }
    if (target == null) {
      throw const SocketException('host has no address');
    }
    var cancelled = false;
    final task = await Socket.startConnect(target, url.port);
    final socket = task.socket.then<Socket>((socket) async {
      if (cancelled) {
        socket.destroy();
        throw const SocketException('fetch cancelled');
      }
      if (url.scheme != 'https') return socket;
      try {
        // The certificate is checked against the name in the URL, never
        // against the address that was connected to.
        return await SecureSocket.secure(socket, host: url.host);
      } on Object {
        socket.destroy();
        rethrow;
      }
    });
    return ConnectionTask.fromSocket(socket, () {
      cancelled = true;
      task.cancel();
    });
  }

  static bool _mayFetch(Uri uri, bool allowPrivate) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) return false;
    return allowPrivate || !TransportSecurity.isPrivateHost(uri.host);
  }

  /// Downloads at most [maxBytes] of [uri]; null for anything refused, failed,
  /// too large or too slow. The failure reason never reaches the caller.
  static Future<Uint8List?> bytes(
    Uri uri, {
    required int maxBytes,
    bool allowPrivate = false,
  }) async {
    HttpClientRequest? active;
    // Covers the body too; a stalled stream must not hold a slot forever.
    final timer = Timer(timeout, () {
      try {
        active?.abort();
      } on Object {
        // Already finished.
      }
    });
    try {
      return await _run(uri, maxBytes, allowPrivate, (request) {
        active = request;
      });
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint(
          'RemoteFetch failed: ${TransportSecurity.redactUrl(uri.toString())} '
          '(${TransportSecurity.redactText('$error')})',
        );
      }
      return null;
    } finally {
      timer.cancel();
    }
  }

  static Future<Uint8List?> _run(
    Uri uri,
    int maxBytes,
    bool allowPrivate,
    void Function(HttpClientRequest) onActive,
  ) async {
    final client = allowPrivate ? _direct : _guarded;
    var target = uri;
    for (var redirects = 0; redirects <= maxRedirects; redirects += 1) {
      if (!_mayFetch(target, allowPrivate)) return null;
      final request = await client.getUrl(target);
      onActive(request);
      // Redirects are followed by hand so that each hop is validated.
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'text/html,image/*,*/*');
      final response = await request.close();
      const redirectCodes = {301, 302, 303, 307, 308};
      if (redirectCodes.contains(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        if (location == null || redirects == maxRedirects) return null;
        target = target.resolve(location);
        continue;
      }
      if (response.statusCode < 200 || response.statusCode >= 400) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
        // Measured after decompression, so a compressed body counts at full
        // size.
        if (builder.length > maxBytes) {
          request.abort();
          return null;
        }
      }
      return builder.takeBytes();
    }
    return null;
  }

  /// [bytes] behind a small LRU, at most four downloads at a time.
  static Future<Uint8List?> image(Uri uri, {bool allowPrivate = false}) {
    return _limited(() async {
      // A refused URL is not cached: the same image in a later message gets a
      // fresh chance (for example after the network comes back).
      final key = '${allowPrivate ? 'user' : 'agent'} $uri';
      final hit = _cache.remove(key);
      if (hit != null) {
        _cache[key] = hit;
        return hit;
      }
      final data = await bytes(
        uri,
        maxBytes: maxImageBytes,
        allowPrivate: allowPrivate,
      );
      if (data == null) return null;
      _remember(key, data);
      return data;
    });
  }

  static Future<T> _limited<T>(Future<T> Function() action) async {
    if (_inFlight >= 4) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _inFlight += 1;
    }
    try {
      return await action();
    } finally {
      final next = _waiting.isEmpty ? null : _waiting.removeFirst();
      if (next == null) {
        _inFlight -= 1;
      } else {
        next.complete();
      }
    }
  }

  static void _remember(String key, Uint8List data) {
    if (data.length > _maxCacheBytes) return;
    _cache[key] = data;
    _cacheBytes += data.length;
    while (_cache.length > _maxCacheEntries || _cacheBytes > _maxCacheBytes) {
      final oldest = _cache.keys.first;
      _cacheBytes -= _cache.remove(oldest)!.length;
    }
  }

  @visibleForTesting
  static void clearCacheForTest() {
    _cache.clear();
    _cacheBytes = 0;
  }
}
