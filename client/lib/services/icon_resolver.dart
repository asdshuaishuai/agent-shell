import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/mini_app.dart';
import 'transport_security.dart';

/// Finds and caches a real icon for a mini app.
///
/// Web pages are parsed for apple-touch-icon / manifest / icon links, remote
/// ACP endpoints fall back to the host's favicon, and everything is stored as
/// a local file so the home screen never depends on the network.
class IconResolver {
  IconResolver._();

  static const _maxHtmlBytes = 512 * 1024;
  static const _maxManifestBytes = 512 * 1024;
  static const _maxIconBytes = 2 * 1024 * 1024;
  static const _timeout = Duration(seconds: 10);

  static Directory? _cacheDir;
  static final Set<String> _inFlight = {};

  static Future<void> init() async {
    try {
      _cacheDir = await _ensureDir();
    } on Object {
      // Icons are optional.
    }
  }

  @visibleForTesting
  static void resetForTest() {
    _cacheDir = null;
    _inFlight.clear();
  }

  /// Resolves a stored [iconFile] to an existing absolute path.
  static String? pathFor(String? iconFile) {
    if (iconFile == null) return null;
    final dir = _cacheDir;
    if (dir == null) return null;
    final file = File(p.join(dir.path, iconFile));
    return file.existsSync() ? file.path : null;
  }

  static Future<String?> resolveForApp(MiniApp app, {Uri? pageUri}) {
    if (app.iconFile != null) return Future.value(app.iconFile);
    if (app.kind == MiniAppKind.web) {
      final web = app.web;
      if (web == null) return Future.value(null);
      if (web.transport == WebTransportKind.tether) {
        if (pageUri == null) return Future.value(null);
        return resolveForWeb(appId: app.id, pageUri: pageUri, viaProxy: true);
      }
      final raw = pageUri?.toString() ?? web.lastUrl ?? web.url;
      final uri = raw == null ? null : Uri.tryParse(raw);
      if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
        return Future.value(null);
      }
      return resolveForWeb(appId: app.id, pageUri: uri);
    }

    final spec = app.acp;
    if (spec == null || spec.transport == AcpTransportKind.local) {
      return Future.value(null);
    }
    return resolveForAcp(appId: app.id, target: spec.target);
  }

  static Future<String?> resolveForWeb({
    required String appId,
    required Uri pageUri,
    bool viaProxy = false,
  }) {
    return _resolveFrom(pageUri, appId, proxyBase: viaProxy ? pageUri : null);
  }

  static Future<String?> resolveForAcp({
    required String appId,
    required String target,
  }) {
    final uri = Uri.tryParse(target);
    if (uri == null || uri.host.isEmpty) return Future.value(null);
    if (uri.scheme != 'ws' &&
        uri.scheme != 'wss' &&
        uri.scheme != 'http' &&
        uri.scheme != 'https') {
      return Future.value(null);
    }
    final httpScheme = uri.scheme == 'wss' || uri.scheme == 'https'
        ? 'https'
        : 'http';
    final base = Uri(
      scheme: httpScheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
    );
    return _resolveFrom(base, appId);
  }

  static Future<String?> _resolveFrom(
    Uri pageUri,
    String appId, {
    Uri? proxyBase,
  }) async {
    if (_inFlight.contains(appId)) return null;
    _inFlight.add(appId);
    try {
      final candidates = <_Candidate>[];
      final htmlBytes = await _get(pageUri, _maxHtmlBytes);
      if (htmlBytes != null) {
        final html = utf8.decode(htmlBytes, allowMalformed: true);
        final parsed = _parseLinks(html, pageUri);
        candidates.addAll(parsed.icons);
        final manifest = parsed.manifest;
        if (manifest != null) {
          final manifestUri = _rewrite(manifest, proxyBase);
          final manifestBytes = await _get(manifestUri, _maxManifestBytes);
          if (manifestBytes != null) {
            candidates.addAll(
              _parseManifest(
                utf8.decode(manifestBytes, allowMalformed: true),
                manifest,
              ),
            );
          }
        }
      }

      candidates.add(
        _Candidate(
          pageUri.replace(path: '/favicon.ico', query: null, fragment: null),
          1,
          0,
        ),
      );
      candidates.sort((a, b) {
        final priority = b.priority.compareTo(a.priority);
        if (priority != 0) return priority;
        return b.size.compareTo(a.size);
      });

      final seen = <String>{};
      for (final candidate in candidates) {
        final target = _rewrite(candidate.uri, proxyBase);
        if (!seen.add(target.toString())) continue;
        final bytes = await _get(target, _maxIconBytes);
        if (bytes == null) continue;
        final extension = _imageExtension(bytes);
        if (extension == null) continue;
        return await _save(appId, bytes, extension);
      }
      return null;
    } on Object catch (error) {
      if (kDebugMode) debugPrint('IconResolver failed: $error');
      return null;
    } finally {
      _inFlight.remove(appId);
    }
  }

  static _ParsedLinks _parseLinks(String html, Uri pageUri) {
    final icons = <_Candidate>[];
    Uri? manifest;
    final tags = RegExp(
      r'<link\b[^>]*>',
      caseSensitive: false,
    ).allMatches(html);
    for (final match in tags) {
      final tag = match.group(0);
      if (tag == null) continue;
      final rel = _attribute(tag, 'rel')?.toLowerCase() ?? '';
      final href = _attribute(tag, 'href');
      if (href == null || href.isEmpty) continue;
      final relationships = rel.split(RegExp(r'\s+'));
      if (relationships.contains('manifest')) {
        manifest = _resolve(pageUri, href);
        continue;
      }
      final apple =
          relationships.contains('apple-touch-icon') ||
          relationships.contains('apple-touch-icon-precomposed');
      final icon =
          relationships.contains('icon') ||
          (relationships.contains('shortcut') &&
              relationships.contains('icon'));
      if (!apple && !icon) continue;
      final resolved = _resolve(pageUri, href);
      if (resolved == null) continue;
      icons.add(
        _Candidate(
          resolved,
          apple ? 3 : 2,
          _largestSize(_attribute(tag, 'sizes')),
        ),
      );
    }
    return _ParsedLinks(icons, manifest);
  }

  static List<_Candidate> _parseManifest(String source, Uri manifestUri) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map) return const [];
      final icons = decoded['icons'];
      if (icons is! List) return const [];
      final result = <_Candidate>[];
      for (final entry in icons) {
        if (entry is! Map) continue;
        final src = entry['src'];
        if (src is! String || src.isEmpty) continue;
        final resolved = _resolve(manifestUri, src);
        if (resolved == null) continue;
        result.add(
          _Candidate(resolved, 4, _largestSize(entry['sizes']?.toString())),
        );
      }
      return result;
    } on FormatException {
      return const [];
    }
  }

  static String? _attribute(String tag, String name) {
    final pattern = RegExp(
      '\\b$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
      caseSensitive: false,
    );
    final match = pattern.firstMatch(tag);
    return match?.group(1) ?? match?.group(2);
  }

  static Uri? _resolve(Uri base, String href) {
    final uri = Uri.tryParse(href.trim());
    if (uri == null) return null;
    final resolved = base.resolveUri(uri);
    if (resolved.scheme != 'http' && resolved.scheme != 'https') return null;
    return resolved;
  }

  static Uri _rewrite(Uri target, Uri? proxyBase) {
    if (proxyBase == null) return target;
    if (target.host == proxyBase.host && target.port == proxyBase.port) {
      return target;
    }
    return proxyBase.replace(
      path: target.path.isEmpty ? '/' : target.path,
      query: target.hasQuery ? target.query : null,
      fragment: null,
    );
  }

  static int _largestSize(String? sizes) {
    if (sizes == null) return 0;
    var largest = 0;
    for (final match in RegExp(r'(\d+)x(\d+)').allMatches(sizes)) {
      final value = int.tryParse(match.group(1) ?? '') ?? 0;
      if (value > largest) largest = value;
    }
    return largest;
  }

  static String? _imageExtension(Uint8List bytes) {
    if (bytes.length > 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length > 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length > 12 &&
        String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
      return 'webp';
    }
    if (bytes.length > 4 &&
        String.fromCharCodes(bytes.sublist(0, 4)) == 'GIF8') {
      return 'gif';
    }
    return null;
  }

  static Future<Uint8List?> _get(Uri uri, int maxBytes) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      return await (() async {
        final request = await client.getUrl(uri);
        request.followRedirects = true;
        request.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
          'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
          'Mobile/15E148 Safari/604.1 AgentShell/1.0',
        );
        request.headers.set(HttpHeaders.acceptHeader, 'text/html,image/*,*/*');
        final response = await request.close();
        if (response.statusCode < 200 || response.statusCode >= 400) {
          await response.drain();
          return null;
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          builder.add(chunk);
          if (builder.length > maxBytes) return null;
        }
        return builder.takeBytes();
      })().timeout(_timeout);
    } on Object catch (error) {
      if (kDebugMode) {
        debugPrint(
          'IconResolver fetch failed: ${TransportSecurity.redactUrl(uri.toString())} '
          '(${TransportSecurity.redactText('$error')})',
        );
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<Directory> _ensureDir() async {
    final existing = _cacheDir;
    if (existing != null) return existing;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'icons'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _cacheDir = dir;
    return dir;
  }

  static Future<String> _save(
    String appId,
    Uint8List bytes,
    String extension,
  ) async {
    final dir = await _ensureDir();
    final safe = appId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final name = 'icon_$safe.$extension';
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(bytes, flush: true);
    await for (final entity in dir.list()) {
      if (entity is! File || entity.path == file.path) continue;
      if (!p.basename(entity.path).startsWith('icon_$safe.')) continue;
      try {
        await entity.delete();
      } on FileSystemException {
        // Stale icon left behind; harmless.
      }
    }
    return name;
  }
}

class _Candidate {
  _Candidate(this.uri, this.priority, this.size);

  final Uri uri;
  final int priority;
  final int size;
}

class _ParsedLinks {
  _ParsedLinks(this.icons, this.manifest);

  final List<_Candidate> icons;
  final Uri? manifest;
}
