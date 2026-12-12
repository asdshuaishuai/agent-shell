import 'dart:convert';
import 'dart:io';

import 'package:agent_shell_mvp/services/agent_models.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the bridge answers `GET /models` with, as the plugin of StepCode.
const answer = {
  'ok': true,
  'agent': 'step',
  'providers': [
    {
      'id': 'teleai',
      'baseUrl': 'https://api-maas.teleai.com.cn/v1',
      'api': 'openai-responses',
      'models': ['xing4.1-preview', 'xing4.1'],
    },
    {
      'id': 'bare',
      'models': ['m'],
    },
    {'id': ''},
    'nope',
    42,
  ],
};

void main() {
  test(
    'the endpoint is the bridge address, over HTTP, without what was added',
    () {
      expect(
        AgentModelClient.endpoint(
          'ws://127.0.0.1:8799/step?cwd=/work&session=s_1',
          agent: 'step',
        ).toString(),
        'http://127.0.0.1:8799/models?agent=step',
      );
      expect(
        AgentModelClient.endpoint(
          'wss://bridge.example/step',
          agent: 'step',
        ).toString(),
        'https://bridge.example/models?agent=step',
      );
      // The token rides in a header, never in the address.
      final withToken = AgentModelClient.endpoint(
        'ws://127.0.0.1:8799/step?token=abc',
        agent: 'step',
      );
      expect(withToken.queryParameters.containsKey('token'), isFalse);
    },
  );

  test('an answer is read by provider, and by what each serves', () {
    final endpoints = AgentModelEndpoints.parse(answer);
    expect(endpoints.providers, hasLength(2));
    expect(endpoints.providers.first.id, 'teleai');
    expect(
      endpoints.providers.first.baseUrl,
      'https://api-maas.teleai.com.cn/v1',
    );
    expect(endpoints.providers.first.api, 'openai-responses');
    // Said without one, a provider has no endpoint to show.
    expect(endpoints.providers.last.baseUrl, isNull);
    expect(endpoints.providers.last.api, isNull);

    // By the name an agent writes a model as, then by what is listed.
    final teleai = endpoints.ofModel('teleai/xing4.1-preview');
    expect(teleai?.baseUrl, 'https://api-maas.teleai.com.cn/v1');
    expect(identical(endpoints.ofModel('xing4.1'), teleai), isTrue);
    expect(identical(endpoints.ofModel('m'), endpoints.providers.last), isTrue);
    expect(endpoints.ofModel('other/x'), isNull);
    expect(endpoints.ofModel('bare/x')?.id, 'bare');
  });

  test('what is not such an answer is no endpoints at all', () {
    for (final body in [
      null,
      'text',
      7,
      [],
      {},
      {'providers': 'no'},
      {'providers': null},
    ]) {
      expect(
        identical(AgentModelEndpoints.parse(body), AgentModelEndpoints.empty),
        isTrue,
        reason: '$body',
      );
    }
    expect(AgentModelEndpoints.empty.ofModel('a/b'), isNull);
  });

  test('asks the bridge once in a while, with the token as a header', () async {
    secureStoreForTesting = MemorySecureStore();
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    AgentModelClient.clearCache();
    addTearDown(() {
      AgentModelClient.debugFetch = null;
      AgentModelClient.clearCache();
      secureStoreForTesting = null;
      BridgeCredentials.debugTokenFile = null;
    });

    final seen = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      seen.add(request.headers.value(HttpHeaders.authorizationHeader));
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(answer));
      await request.response.close();
    });
    final port = server.port;
    await BridgeCredentials.instance.save(
      Uri.parse('ws://127.0.0.1:$port/step'),
      'a token that stays in a header',
    );

    final endpoints = await AgentModelClient.fetch(
      'ws://127.0.0.1:$port/step?cwd=/work',
      agent: 'step',
    );
    expect(endpoints.providers.first.id, 'teleai');
    expect(seen, ['Bearer a token that stays in a header']);
    // The question of the workspace does not make it another bridge.
    await AgentModelClient.fetch(
      'ws://127.0.0.1:$port/step?cwd=/other',
      agent: 'step',
    );
    expect(seen, hasLength(1), reason: 'asked once in a while');

    // Another agent is another question, with no token of a stranger's.
    await AgentModelClient.fetch('ws://127.0.0.1:$port/x', agent: 'nobody');
    expect(seen, hasLength(2));
  });

  test('a bridge from before there were endpoints says nothing, and is asked again', () async {
    secureStoreForTesting = MemorySecureStore();
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    AgentModelClient.clearCache();
    addTearDown(() {
      AgentModelClient.clearCache();
      secureStoreForTesting = null;
      BridgeCredentials.debugTokenFile = null;
    });

    var asked = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      asked += 1;
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
    final port = server.port;
    final target = 'ws://127.0.0.1:$port/step';

    expect(
      identical(
        await AgentModelClient.fetch(target, agent: 'step'),
        AgentModelEndpoints.empty,
      ),
      isTrue,
    );
    // Not kept: the bridge may be a new one next time.
    expect(
      identical(
        await AgentModelClient.fetch(target, agent: 'step'),
        AgentModelEndpoints.empty,
      ),
      isTrue,
    );
    expect(asked, 2);

    // Nowhere to ask is not an error either.
    expect(
      identical(
        await AgentModelClient.fetch('not an address', agent: 'step'),
        AgentModelEndpoints.empty,
      ),
      isTrue,
    );
  });

  test('a stand-in answers in place of the bridge', () async {
    AgentModelClient.debugFetch = (target, {required agent}) async =>
        AgentModelEndpoints.parse({
          'providers': [
            {'id': 'local', 'baseUrl': 'http://localhost:11434/v1'},
          ],
        });
    addTearDown(() => AgentModelClient.debugFetch = null);

    final endpoints = await AgentModelClient.fetch(
      'ws://127.0.0.1:8799/step',
      agent: 'step',
    );
    expect(
      endpoints.ofModel('local/llama3.1:8b')?.baseUrl,
      'http://localhost:11434/v1',
    );
  });
}
