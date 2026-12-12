import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'bridge_agents.dart';
import 'bridge_credentials.dart';

/// One place an agent's models are served from, as its bridge said.
class AgentModelProvider {
  const AgentModelProvider({
    required this.id,
    this.baseUrl,
    this.api,
    this.models = const [],
  });

  /// As the agent's own configuration names it, e.g. `teleai`.
  final String id;

  /// Where the requests go, without anything that would let them in. Null
  /// when the agent did not say.
  final String? baseUrl;

  /// How it talks to that endpoint, e.g. `openai-responses`, when it said.
  final String? api;

  /// The ids of the models it serves there.
  final List<String> models;
}

/// Where an agent's models are served from. Empty for an agent whose bridge
/// does not say: one from before it did, or one that has no such thing.
class AgentModelEndpoints {
  const AgentModelEndpoints(this.providers);

  static const empty = AgentModelEndpoints([]);

  final List<AgentModelProvider> providers;

  /// The provider of `model`, which an agent writes as `provider/model` or
  /// lists under a provider; null when none says it serves that one.
  AgentModelProvider? ofModel(String model) {
    final slash = model.indexOf('/');
    if (slash > 0) {
      final id = model.substring(0, slash);
      for (final provider in providers) {
        if (provider.id == id) return provider;
      }
    }
    for (final provider in providers) {
      if (provider.models.contains(model)) return provider;
    }
    return null;
  }

  /// From the bridge's answer to `GET /models`, or empty when it is not one.
  static AgentModelEndpoints parse(Object? body) {
    if (body is! Map) return empty;
    final raw = body['providers'];
    if (raw is! List) return empty;
    final providers = <AgentModelProvider>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = item['id'];
      if (id is! String || id.isEmpty) continue;
      String? text(String key) {
        final value = item[key];
        return value is String && value.isNotEmpty ? value : null;
      }

      final models = item['models'];
      providers.add(
        AgentModelProvider(
          id: id,
          baseUrl: text('baseUrl'),
          api: text('api'),
          models: List.unmodifiable([
            for (final model in models is List ? models : const [])
              if (model is String && model.isNotEmpty) model,
          ]),
        ),
      );
    }
    return AgentModelEndpoints(List.unmodifiable(providers));
  }
}

/// Reads where an agent's models are served from over its bridge
/// (`GET /models`), without starting an agent host.
///
/// The answer carries no credentials, only where the requests go, so there is
/// nothing in it to keep secret; it still takes the bridge token to ask, like
/// every other catalog of the bridge.
abstract final class AgentModelClient {
  /// Stands in for the bridge's answer while under test, or for the fixed
  /// data of the demo. Null in normal use.
  static Future<AgentModelEndpoints?> Function(
    String target, {
    required String agent,
  })?
  debugFetch;

  /// The most one answer is allowed to be.
  static const maxBytes = 1024 * 1024;

  /// How long an answer stands: the file it comes from is not read per view.
  static const standsFor = Duration(minutes: 5);

  static final Map<String, ({AgentModelEndpoints endpoints, DateTime at})>
  _cache = {};

  static Uri endpoint(String wsTarget, {required String agent}) {
    final uri = Uri.parse(wsTarget);
    return Uri(
      scheme: uri.scheme == 'wss' || uri.scheme == 'https' ? 'https' : 'http',
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '/models',
      queryParameters: {'agent': agent},
    );
  }

  static String _key(String wsTarget, String agent) {
    final uri = Uri.parse(wsTarget);
    return '${uri.host}:${uri.port}/$agent';
  }

  /// Asks the bridge of [wsTarget] once in a while; nothing is thrown, an
  /// agent whose bridge does not say has [AgentModelEndpoints.empty].
  static Future<AgentModelEndpoints> fetch(
    String wsTarget, {
    required String agent,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (Uri.tryParse(wsTarget)?.host.isNotEmpty != true) {
      return AgentModelEndpoints.empty;
    }
    final standIn = debugFetch;
    if (standIn != null) {
      return await standIn(wsTarget, agent: agent) ?? AgentModelEndpoints.empty;
    }
    final key = _key(wsTarget, agent);
    final known = _cache[key];
    if (known != null && DateTime.now().difference(known.at) < standsFor) {
      return known.endpoints;
    }
    final endpoints = await _read(wsTarget, agent: agent, timeout: timeout);
    if (endpoints != null) {
      _cache[key] = (endpoints: endpoints, at: DateTime.now());
      return endpoints;
    }
    // Asked again next time: the bridge may be one that has not said yet.
    return AgentModelEndpoints.empty;
  }

  /// Null when the bridge did not answer, would not, or is from before it
  /// could.
  static Future<AgentModelEndpoints?> _read(
    String wsTarget, {
    required String agent,
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(endpoint(wsTarget, agent: agent));
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final auth = await BridgeCredentials.headersFor(
        wsTarget,
        bridge: BridgeAgent.all.any((item) => item.id == agent),
      );
      auth.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) return null;
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response) {
        builder.add(chunk);
        if (builder.length > maxBytes) return null;
      }
      return AgentModelEndpoints.parse(
        jsonDecode(utf8.decode(builder.takeBytes())),
      );
    } on Object {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Forgets what was asked, for a test that starts over.
  @visibleForTesting
  static void clearCache() => _cache.clear();
}
