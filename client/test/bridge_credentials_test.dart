import 'dart:io';

import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// A store that refuses every write, as a locked or unavailable keychain would.
class _SealedStore implements SecureStore {
  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {
    throw StateError('sealed');
  }

  @override
  Future<void> delete(String key) async {}
}

void main() {
  late MemorySecureStore secrets;

  setUp(() {
    secrets = MemorySecureStore();
    secureStoreForTesting = secrets;
  });

  tearDown(() => secureStoreForTesting = null);

  group('keyFor', () {
    test('keys a token by host and port, with scheme defaults', () {
      expect(
        BridgeCredentials.keyFor(Uri.parse('ws://192.168.1.10:8790/step')),
        'bridge-token:192.168.1.10:8790',
      );
      expect(
        BridgeCredentials.keyFor(Uri.parse('WS://Bridge.Example:8790/step')),
        'bridge-token:bridge.example:8790',
      );
      expect(
        BridgeCredentials.keyFor(Uri.parse('wss://bridge.example/step')),
        'bridge-token:bridge.example:443',
      );
      expect(
        BridgeCredentials.keyFor(Uri.parse('ws://bridge.example/step')),
        'bridge-token:bridge.example:80',
      );
    });
  });

  group('tokenFor', () {
    final bridge = Uri.parse('ws://127.0.0.1:8790/step');

    test('a saved token applies to that host and port only', () async {
      final credentials = BridgeCredentials(secrets);
      await credentials.save(
        Uri.parse('ws://192.168.1.10:8790/step'),
        '  shared  ',
      );
      expect(
        await credentials.tokenFor(Uri.parse('ws://192.168.1.10:8790/zcode')),
        'shared',
      );
      expect(
        await credentials.tokenFor(Uri.parse('ws://192.168.1.10:8791/zcode')),
        isNull,
      );
      expect(
        await credentials.tokenFor(Uri.parse('ws://192.168.1.11:8790/zcode')),
        isNull,
      );
      await credentials.forget(Uri.parse('ws://192.168.1.10:8790/step'));
      expect(
        await credentials.tokenFor(Uri.parse('ws://192.168.1.10:8790/step')),
        isNull,
      );
    });

    test(
      'a loopback bridge falls back to the token file of this machine',
      () async {
        final dir = await Directory.systemTemp.createTemp('agent-shell-');
        addTearDown(() => dir.delete(recursive: true));
        BridgeCredentials.debugTokenFile = '${dir.path}/bridge-token';
        addTearDown(() => BridgeCredentials.debugTokenFile = null);

        final credentials = BridgeCredentials(secrets);
        expect(await credentials.tokenFor(bridge, bridge: true), isNull);
        await File('${dir.path}/bridge-token').writeAsString('local-secret\n');
        expect(
          await credentials.tokenFor(bridge, bridge: true),
          'local-secret',
        );
        // Not a bridge target: this machine's token is never offered.
        expect(await credentials.tokenFor(bridge), isNull);
        // Another machine's bridge has a different token.
        expect(
          await credentials.tokenFor(
            Uri.parse('ws://192.168.1.10:8790/step'),
            bridge: true,
          ),
          isNull,
        );
        // A token typed for this bridge wins over the file.
        await credentials.save(bridge, 'typed');
        expect(await credentials.tokenFor(bridge, bridge: true), 'typed');
      },
      skip: Platform.isMacOS || Platform.isLinux
          ? false
          : 'reads a file only desktop builds can reach',
    );
  });

  group('headersFor', () {
    test('sends a known token as a bearer header', () async {
      await BridgeCredentials.instance.save(
        Uri.parse('ws://192.168.1.10:8790/step'),
        'shared',
      );
      expect(
        await BridgeCredentials.headersFor('ws://192.168.1.10:8790/step'),
        {'authorization': 'Bearer shared'},
      );
    });

    test('a token still in the URL is used, as a header', () async {
      expect(
        await BridgeCredentials.headersFor('ws://host:8790/step?token=abc'),
        {'authorization': 'Bearer abc'},
      );
    });

    test('no token means no header', () async {
      expect(
        await BridgeCredentials.headersFor('ws://host:8790/step'),
        isEmpty,
      );
      expect(await BridgeCredentials.headersFor('not a url'), isEmpty);
    });

    test('a store that cannot be read does not block the lookup', () async {
      secureStoreForTesting = _SealedStore();
      expect(
        await BridgeCredentials.headersFor('ws://192.168.1.10:8790/step'),
        isEmpty,
      );
    });
  });

  group('withoutTokenQuery', () {
    test('removes only the token and keeps the rest byte for byte', () {
      expect(
        BridgeCredentials.withoutTokenQuery(
          'wss://h:8790/step?cwd=/Volumes/dev/app&token=a%2Bb&x=1',
        ),
        'wss://h:8790/step?cwd=/Volumes/dev/app&x=1',
      );
      expect(
        BridgeCredentials.withoutTokenQuery('wss://h:8790/step?token=abc'),
        'wss://h:8790/step',
      );
      expect(
        BridgeCredentials.withoutTokenQuery('wss://h:8790/step?cwd=/a%20b'),
        'wss://h:8790/step?cwd=/a%20b',
      );
      expect(
        BridgeCredentials.withoutTokenQuery('wss://h:8790/step'),
        'wss://h:8790/step',
      );
    });
  });

  group('absorbToken', () {
    test(
      'moves a bridge token out of the URL and keeps the other query',
      () async {
        final result = await BridgeCredentials.absorbToken(
          'ws://192.168.1.10:8790/step?token=abc&cwd=/Volumes/dev/app',
          bridge: true,
        );
        expect(result, 'ws://192.168.1.10:8790/step?cwd=/Volumes/dev/app');
        expect(await secrets.read('bridge-token:192.168.1.10:8790'), 'abc');
      },
    );

    test('leaves another server its own token parameter', () async {
      const url = 'wss://agent.example/ws?token=abc';
      expect(await BridgeCredentials.absorbToken(url), url);
      expect(secrets, isEmpty);
    });

    test('does nothing when there is no token', () async {
      const url = 'ws://192.168.1.10:8790/step?cwd=/tmp';
      expect(await BridgeCredentials.absorbToken(url, bridge: true), url);
    });

    test(
      'reports a store that cannot be written, so the URL can stay',
      () async {
        secureStoreForTesting = _SealedStore();
        await expectLater(
          BridgeCredentials.absorbToken(
            'ws://host:8790/step?token=abc',
            bridge: true,
          ),
          throwsStateError,
        );
      },
    );
  });

  group('isAuthFailure', () {
    test("recognises a handshake the bridge did not upgrade", () {
      expect(
        BridgeCredentials.isAuthFailure(
          const WebSocketException(
            "Connection to 'http://127.0.0.1:8790/step' was not upgraded to "
            'websocket, HTTP status code: 401',
          ),
        ),
        isTrue,
      );
      expect(
        BridgeCredentials.isAuthFailure(Exception('HTTP/1.1 403 Forbidden')),
        isTrue,
      );
      expect(
        BridgeCredentials.isAuthFailure(Exception('401 Unauthorized')),
        isTrue,
      );
    });

    test('does not mistake other failures for rejected credentials', () {
      expect(
        BridgeCredentials.isAuthFailure(
          const WebSocketException('Connection refused'),
        ),
        isFalse,
      );
      expect(
        BridgeCredentials.isAuthFailure(
          Exception('port 4013 is not a status code'),
        ),
        isFalse,
      );
      expect(
        BridgeCredentials.isAuthFailure(Exception('HTTP status code: 502')),
        isFalse,
      );
    });
  });
}
