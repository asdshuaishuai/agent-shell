import 'dart:convert';
import 'dart:io';

import 'package:agent_shell_mvp/services/icon_resolver.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late HttpServer server;
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO7Z0K0AAAAASUVORK5CYII=',
  );

  Future<int> serve({
    required String Function(int port) html,
    String? manifest,
    String? iconPath,
    bool favicon = false,
  }) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      if (path == '/manifest.webmanifest' && manifest != null) {
        request.response.headers.contentType = ContentType.json;
        request.response.write(manifest);
      } else if (path == (iconPath ?? '/icon.png')) {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(png);
      } else if (path == '/favicon.ico' && favicon) {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(png);
      } else if (path == '/acp') {
        request.response.statusCode = HttpStatus.notFound;
      } else {
        request.response.headers.contentType = ContentType.html;
        request.response.write(html(server.port));
      }
      await request.response.close();
    });
    return server.port;
  }

  setUp(() async {
    // flutter_test replaces HttpClient with a 400-returning mock.
    HttpOverrides.global = null;
    tempDir = await Directory.systemTemp.createTemp('agent_shell_icons');
    IconResolver.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tempDir.path,
        );
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await server.close(force: true);
    await tempDir.delete(recursive: true);
  });

  test('picks the apple-touch-icon and caches it locally', () async {
    final port = await serve(
      html: (_) =>
          '<html><head><link rel="apple-touch-icon" sizes="180x180" '
          'href="/icon.png"></head></html>',
      iconPath: '/icon.png',
    );

    final file = await IconResolver.resolveForWeb(
      appId: 'web-apple',
      pageUri: Uri.parse('http://127.0.0.1:$port/'),
    );

    expect(file, isNotNull);
    final path = IconResolver.pathFor(file);
    expect(path, isNotNull);
    expect(File(path!).readAsBytesSync(), png);
  });

  test('prefers a web manifest icon over a plain icon link', () async {
    final port = await serve(
      html: (_) =>
          '<html><head><link rel="icon" href="/small.png">'
          '<link rel="manifest" href="/manifest.webmanifest"></head></html>',
      manifest:
          '{"icons":[{"src":"/big.png","sizes":"512x512","type":"image/png"}]}',
      iconPath: '/big.png',
    );

    final file = await IconResolver.resolveForWeb(
      appId: 'web-manifest',
      pageUri: Uri.parse('http://127.0.0.1:$port/'),
    );

    expect(file, isNotNull);
    expect(File(IconResolver.pathFor(file)!).readAsBytesSync(), png);
  });

  test('falls back to favicon.ico when the page declares no icon', () async {
    final port = await serve(
      html: (_) => '<html><head><title>No icon</title></head></html>',
      iconPath: '/none.png',
      favicon: true,
    );

    final file = await IconResolver.resolveForWeb(
      appId: 'web-favicon',
      pageUri: Uri.parse('http://127.0.0.1:$port/'),
    );

    expect(file, isNotNull);
  });

  test('resolves a remote ACP endpoint from its host favicon', () async {
    final port = await serve(
      html: (_) =>
          '<html><head><link rel="icon" href="/icon.png"></head></html>',
      iconPath: '/icon.png',
    );

    final file = await IconResolver.resolveForAcp(
      appId: 'acp-host',
      target: 'ws://127.0.0.1:$port/acp',
    );

    expect(file, isNotNull);
    expect(File(IconResolver.pathFor(file)!).readAsBytesSync(), png);
  });
}
