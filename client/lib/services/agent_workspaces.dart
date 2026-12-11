import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import '../l10n/app_strings.dart';
import 'acp_session.dart';
import 'bridge_agents.dart';
import 'bridge_credentials.dart';

/// One persisted StepCode task (a JSONL session).
class AgentTaskInfo {
  const AgentTaskInfo({
    required this.id,
    this.name,
    this.preview,
    this.updatedAt,
  });

  final String id;
  final String? name;
  final String? preview;
  final DateTime? updatedAt;

  String get title {
    final explicit = name?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final first = preview?.trim();
    if (first != null && first.isNotEmpty) return first;
    return id;
  }
}

class AgentWorkspaceInfo {
  const AgentWorkspaceInfo({
    required this.cwd,
    required this.name,
    required this.sessionCount,
    required this.sessions,
    this.updatedAt,
  });

  final String cwd;
  final String name;
  final int sessionCount;
  final List<AgentTaskInfo> sessions;
  final DateTime? updatedAt;
}

class AgentWorkspaceIndex {
  const AgentWorkspaceIndex({
    required this.workspaces,
    this.defaultCwd,
    this.maxHosts = 2,
  });

  final List<AgentWorkspaceInfo> workspaces;
  final String? defaultCwd;
  final int maxHosts;

  bool get isEmpty => workspaces.isEmpty;
}

/// Reads the workspace/task catalog exposed by the unified Agent Shell bridge
/// plugin (`GET /workspaces?agent=<id>`) — no agent host is started for this.
class AgentWorkspaceClient {
  /// Stands in for the bridge's answer while under test, or for the fixed
  /// data of the demo. Null in normal use.
  static Future<AgentWorkspaceIndex> Function(String target, {String? agent})?
  debugFetch;

  static Uri workspaceEndpoint(String wsTarget, {String? agent}) {
    final uri = Uri.parse(wsTarget);
    final scheme = uri.scheme == 'wss' || uri.scheme == 'https'
        ? 'https'
        : 'http';
    final query = <String, String>{
      if (agent != null && agent.isNotEmpty) 'agent': agent,
    };
    return Uri(
      scheme: scheme,
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '/workspaces',
      queryParameters: query.isEmpty ? null : query,
    );
  }

  /// Reads the workspace/task catalog.
  ///
  /// The bridge token, when one is known for the endpoint, goes into an
  /// `Authorization` header; the catalog URL itself never carries it.
  static Future<AgentWorkspaceIndex> fetch(
    String wsTarget, {
    String? agent,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final standIn = debugFetch;
    if (standIn != null) return standIn(wsTarget, agent: agent);
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(
        workspaceEndpoint(wsTarget, agent: agent),
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final auth = await BridgeCredentials.headersFor(
        wsTarget,
        bridge: BridgeAgent.all.any((item) => item.id == agent),
      );
      auth.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final body = await (() async {
        const maxBytes = 4 * 1024 * 1024;
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          builder.add(chunk);
          if (builder.length > maxBytes) {
            throw AcpException(AppStrings.current.t('workspace.loadFailed'));
          }
        }
        return utf8.decode(builder.takeBytes());
      })().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        throw AcpException(
          AppStrings.current.t(
            'workspace.loadFailed',
            args: {'status': response.statusCode},
          ),
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw AcpException(AppStrings.current.t('workspace.loadFailed'));
      }
      return _parse(decoded.cast<String, dynamic>());
    } on AcpException {
      rethrow;
    } on Object catch (error) {
      throw AcpException(
        '${AppStrings.current.t('workspace.loadFailed')} $error',
      );
    } finally {
      client.close(force: true);
    }
  }

  static AgentWorkspaceIndex _parse(Map<String, dynamic> body) {
    final raw = body['workspaces'];
    final workspaces = <AgentWorkspaceInfo>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final map = item.cast<String, dynamic>();
        final cwd = map['cwd']?.toString();
        if (cwd == null || cwd.isEmpty) continue;
        final sessions = <AgentTaskInfo>[];
        final rawSessions = map['sessions'];
        if (rawSessions is List) {
          for (final session in rawSessions) {
            if (session is! Map) continue;
            final data = session.cast<String, dynamic>();
            final id = data['id']?.toString();
            if (id == null || id.isEmpty) continue;
            sessions.add(
              AgentTaskInfo(
                id: id,
                name: data['name']?.toString(),
                preview: data['preview']?.toString(),
                updatedAt: DateTime.tryParse(
                  data['updatedAt']?.toString() ?? '',
                )?.toLocal(),
              ),
            );
          }
        }
        sessions.sort((a, b) {
          final left = a.updatedAt;
          final right = b.updatedAt;
          if (left == null && right == null) return 0;
          if (left == null) return 1;
          if (right == null) return -1;
          return right.compareTo(left);
        });
        workspaces.add(
          AgentWorkspaceInfo(
            cwd: cwd,
            name: map['name']?.toString().trim().isNotEmpty == true
                ? map['name'].toString().trim()
                : cwd.split('/').last,
            sessionCount:
                (map['sessionCount'] as num?)?.toInt() ?? sessions.length,
            sessions: sessions,
            updatedAt: DateTime.tryParse(map['updatedAt']?.toString() ?? '')
                ?.toLocal(),
          ),
        );
      }
    }
    final maxHosts = (body['maxHosts'] as num?)?.toInt() ?? 2;
    return AgentWorkspaceIndex(
      workspaces: workspaces,
      defaultCwd: body['defaultCwd']?.toString(),
      maxHosts: maxHosts,
    );
  }

  /// Adds the selected workspace/task to a bridge URL without disturbing any
  /// other query the user typed.
  static String withSelection(
    String wsTarget, {
    required String cwd,
    String? sessionId,
  }) {
    final uri = Uri.parse(wsTarget);
    final query = Map<String, String>.from(uri.queryParameters);
    query['cwd'] = cwd;
    if (sessionId == null || sessionId.isEmpty) {
      query.remove('session');
    } else {
      query['session'] = sessionId;
    }
    return uri.replace(queryParameters: query).toString();
  }
}
