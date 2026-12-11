import 'dart:io';

import 'package:agent_shell_mvp/services/remote_fetch.dart';
import 'package:agent_shell_mvp/widgets/remote_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  var hits = 0;

  setUp(() async {
    // flutter_test swaps HttpClient for a stub that answers 400 to
    // everything, and installs it while the binding initialises. These tests
    // need the real client or every refusal would be vacuous.
    HttpOverrides.global = null;
    RemoteFetch.debugResolver = null;
    RemoteFetch.clearCacheForTest();
    hits = 0;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      hits += 1;
      switch (request.uri.path) {
        case '/redirect':
          request.response
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '/icon')
            ..close();
        case '/loop':
          request.response
            ..statusCode = HttpStatus.found
            ..headers.set(HttpHeaders.locationHeader, '/loop')
            ..close();
        case '/big':
          request.response.add(List<int>.filled(64 * 1024, 1));
          await request.response.close();
        case '/icon':
          request.response.add([1, 2, 3, 4]);
          await request.response.close();
        default:
          request.response
            ..statusCode = HttpStatus.notFound
            ..close();
      }
    });
  });

  tearDown(() async {
    RemoteFetch.debugResolver = null;
    await server.close(force: true);
  });

  Uri local(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  test(
    'agent-supplied URLs never reach a loopback or private address',
    () async {
      for (final uri in [
        local('/icon'),
        Uri.parse('http://localhost:${server.port}/icon'),
        Uri.parse('http://127.1:${server.port}/icon'),
        Uri.parse('http://2130706433/icon'),
        Uri.parse('http://[::1]:${server.port}/icon'),
        Uri.parse('http://169.254.169.254/latest/meta-data/'),
        Uri.parse('http://10.0.0.5/icon'),
      ]) {
        expect(await RemoteFetch.bytes(uri, maxBytes: 1024), isNull);
      }
      // Refused before a connection is opened, not after the request is sent.
      expect(hits, 0);
      // The refusals above came from RemoteFetch, not from a stubbed client.
      expect(HttpOverrides.current, isNull);
    },
  );

  test(
    'a name that resolves to a private address is refused at connect time',
    () async {
      RemoteFetch.debugResolver = (_) async => [InternetAddress.loopbackIPv4];
      final uri = Uri.parse('http://assets.example.test/icon');
      expect(await RemoteFetch.bytes(uri, maxBytes: 1024), isNull);
      expect(hits, 0);
    },
  );

  test('a URL the user added may use a private address', () async {
    final bytes = await RemoteFetch.bytes(
      local('/icon'),
      maxBytes: 1024,
      allowPrivate: true,
    );
    expect(bytes, [1, 2, 3, 4]);
    expect(hits, 1);
  });

  test('follows redirects by hand and gives up on a loop', () async {
    expect(
      await RemoteFetch.bytes(
        local('/redirect'),
        maxBytes: 1024,
        allowPrivate: true,
      ),
      [1, 2, 3, 4],
    );
    expect(
      await RemoteFetch.bytes(
        local('/loop'),
        maxBytes: 1024,
        allowPrivate: true,
      ),
      isNull,
    );
  });

  test('cuts the body at the size cap and refuses other schemes', () async {
    expect(
      await RemoteFetch.bytes(
        local('/big'),
        maxBytes: 1024,
        allowPrivate: true,
      ),
      isNull,
    );
    expect(
      await RemoteFetch.bytes(Uri.parse('file:///etc/passwd'), maxBytes: 1024),
      isNull,
    );
    expect(
      await RemoteFetch.bytes(
        Uri.parse('http://user:secret@127.0.0.1:${server.port}/icon'),
        maxBytes: 1024,
        allowPrivate: true,
      ),
      isNull,
    );
    expect(
      await RemoteFetch.bytes(
        Uri.parse('ws://127.0.0.1:${server.port}/icon'),
        maxBytes: 1024,
        allowPrivate: true,
      ),
      isNull,
    );
    expect(hits, 1);
  });

  test('an image is downloaded once and then served from the LRU', () async {
    final uri = local('/icon');
    expect(await RemoteFetch.image(uri, allowPrivate: true), [1, 2, 3, 4]);
    expect(await RemoteFetch.image(uri, allowPrivate: true), [1, 2, 3, 4]);
    expect(hits, 1);
    // Agent-supplied images never reuse what a user-added app fetched.
    expect(await RemoteFetch.image(uri), isNull);
    expect(hits, 1);
  });

  testWidgets('a chat image on a private address shows the fallback', (
    tester,
  ) async {
    Widget fallback(BuildContext context) => const Text('image blocked');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteImage(uri: local('/icon'), fallback: fallback),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('image blocked'), findsOneWidget);
    expect(hits, 0);
  });
}
