import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import '../l10n/app_strings.dart';
import 'bridge_agents.dart';
import 'bridge_credentials.dart';

/// One thing in a folder of a workspace.
enum WorkspaceFileKind { dir, file }

class WorkspaceFileEntry {
  const WorkspaceFileEntry({
    required this.name,
    required this.kind,
    this.size = 0,
  });

  final String name;
  final WorkspaceFileKind kind;
  final int size;

  bool get isDir => kind == WorkspaceFileKind.dir;
}

/// A file of a workspace as text, as far as the bridge gave it.
class WorkspaceFileText {
  const WorkspaceFileText({
    required this.path,
    required this.size,
    required this.content,
    this.truncated = false,
    this.binary = false,
  });

  /// Where the file is, from the workspace's folder.
  final String path;
  final int size;
  final String content;

  /// The file is larger than one answer carries; [content] is its first part.
  final bool truncated;

  /// The file is not text; [content] is empty.
  final bool binary;
}

/// Why the files of a workspace could not be read.
enum WorkspaceFilesProblem {
  /// The agent's bridge does not serve files, as one from before it did not,
  /// or it could not be reached.
  unavailable,

  /// The bridge refused the token.
  unauthorized,

  /// The folder is not one the agent's catalog lists.
  notWorkspace,

  /// Nothing is there by that name, or it is not one to be shown.
  notFound,

  failed,
}

/// What to tell the user about [problem].
String workspaceFilesProblemText(
  WorkspaceFilesProblem problem, {
  String? agent,
}) => switch (problem) {
  WorkspaceFilesProblem.unavailable => AppStrings.current.t(
    'workbench.filesUnavailable',
  ),
  WorkspaceFilesProblem.unauthorized => AppStrings.current.t(
    'workbench.filesUnauthorized',
  ),
  WorkspaceFilesProblem.notWorkspace => AppStrings.current.t(
    'workbench.filesNotWorkspace',
    args: {'agent': agent ?? ''},
  ),
  WorkspaceFilesProblem.notFound => AppStrings.current.t(
    'workbench.filesNotFound',
  ),
  WorkspaceFilesProblem.failed => AppStrings.current.t('workbench.filesFailed'),
};

/// Reads the folders and files of a workspace over its agent's bridge
/// (`GET /files` and `GET /file`), without starting an agent host.
///
/// The bridge only serves a folder its own catalog lists, so the client never
/// has to be trusted with where to read.
class WorkspaceFilesClient {
  /// Stands in for the bridge's answer while under test, or for the fixed
  /// data of the demo. Null in normal use.
  static Future<List<WorkspaceFileEntry>> Function(
    String target, {
    required String agent,
    required String cwd,
    required String path,
  })?
  debugList;

  static Future<WorkspaceFileText> Function(
    String target, {
    required String agent,
    required String cwd,
    required String path,
  })?
  debugRead;

  /// The most one listing is allowed to be.
  static const maxListingBytes = 4 * 1024 * 1024;

  /// The most one file is allowed to be: the bridge cuts it there.
  static const maxFileBytes = 1024 * 1024 + 64 * 1024;

  static Uri _endpoint(
    String wsTarget, {
    required String agent,
    required String cwd,
    required String path,
    required bool reading,
  }) {
    final uri = Uri.parse(wsTarget);
    return Uri(
      scheme: uri.scheme == 'wss' || uri.scheme == 'https' ? 'https' : 'http',
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: reading ? '/file' : '/files',
      queryParameters: {'agent': agent, 'cwd': cwd, 'path': path},
    );
  }

  /// Lists the folder at [path] of the workspace at [cwd].
  static Future<List<WorkspaceFileEntry>> list(
    String wsTarget, {
    required String agent,
    required String cwd,
    String path = '',
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final standIn = debugList;
    if (standIn != null) {
      return standIn(wsTarget, agent: agent, cwd: cwd, path: path);
    }
    final (status, body) = await _get(
      _endpoint(wsTarget, agent: agent, cwd: cwd, path: path, reading: false),
      wsTarget,
      agent: agent,
      timeout: timeout,
      maxBytes: maxListingBytes,
    );
    // An answer that is not a JSON object is no answer, whatever its status.
    if (status != HttpStatus.ok || body == null) {
      throw _problem(status, body ?? const <String, dynamic>{});
    }
    final entries = <WorkspaceFileEntry>[];
    final raw = body['entries'];
    if (raw is List) {
      for (final item in raw) {
        if (item is! Map) continue;
        final name = item['name']?.toString();
        if (name == null || name.isEmpty) continue;
        entries.add(
          WorkspaceFileEntry(
            name: name,
            kind: item['kind'] == 'dir'
                ? WorkspaceFileKind.dir
                : WorkspaceFileKind.file,
            size: (item['size'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }
    return entries;
  }

  /// Reads the file at [path] of the workspace at [cwd].
  static Future<WorkspaceFileText> read(
    String wsTarget, {
    required String agent,
    required String cwd,
    required String path,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final standIn = debugRead;
    if (standIn != null) {
      return standIn(wsTarget, agent: agent, cwd: cwd, path: path);
    }
    final (status, body) = await _get(
      _endpoint(wsTarget, agent: agent, cwd: cwd, path: path, reading: true),
      wsTarget,
      agent: agent,
      timeout: timeout,
      maxBytes: maxFileBytes,
    );
    // An answer that is not a JSON object is no answer, whatever its status.
    if (status != HttpStatus.ok || body == null) {
      throw _problem(status, body ?? const <String, dynamic>{});
    }
    return WorkspaceFileText(
      path: path,
      size: (body['size'] as num?)?.toInt() ?? 0,
      content: body['binary'] == true ? '' : body['content']?.toString() ?? '',
      truncated: body['truncated'] == true,
      binary: body['binary'] == true,
    );
  }

  /// One GET on the bridge: its status and, when it sent one, its JSON.
  /// The body is null when what came back was no JSON object at all.
  ///
  /// The bridge token, when one is known for the endpoint, goes into an
  /// `Authorization` header; the URL itself never carries it.
  static Future<(int, Map<String, dynamic>?)> _get(
    Uri uri,
    String wsTarget, {
    required String agent,
    required Duration timeout,
    required int maxBytes,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final auth = await BridgeCredentials.headersFor(
        wsTarget,
        bridge: BridgeAgent.all.any((item) => item.id == agent),
      );
      auth.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final text = await (() async {
        final builder = BytesBuilder(copy: false);
        await for (final chunk in response) {
          builder.add(chunk);
          if (builder.length > maxBytes) {
            throw const WorkspaceFilesException(WorkspaceFilesProblem.failed);
          }
        }
        return utf8.decode(builder.takeBytes(), allowMalformed: true);
      })().timeout(timeout);
      if (text.trim().isEmpty) return (response.statusCode, null);
      final decoded = jsonDecode(text);
      return (
        response.statusCode,
        decoded is Map ? decoded.cast<String, dynamic>() : null,
      );
    } on WorkspaceFilesException {
      rethrow;
    } on Object {
      throw const WorkspaceFilesException(WorkspaceFilesProblem.unavailable);
    } finally {
      client.close(force: true);
    }
  }

  /// What a status says. A bridge from before there were files answers 404
  /// with nothing at all; one that serves them says why not in JSON.
  static WorkspaceFilesException _problem(
    int status,
    Map<String, dynamic> body,
  ) {
    final error = body['error']?.toString() ?? '';
    return WorkspaceFilesException(switch (status) {
      HttpStatus.ok => WorkspaceFilesProblem.failed,
      HttpStatus.unauthorized || HttpStatus.forbidden
          when error.contains('token') =>
        WorkspaceFilesProblem.unauthorized,
      HttpStatus.forbidden => WorkspaceFilesProblem.notWorkspace,
      HttpStatus.notFound when error.isNotEmpty =>
        WorkspaceFilesProblem.notFound,
      HttpStatus.notFound => WorkspaceFilesProblem.unavailable,
      HttpStatus.gatewayTimeout ||
      HttpStatus.serviceUnavailable => WorkspaceFilesProblem.unavailable,
      _ => WorkspaceFilesProblem.failed,
    });
  }
}

class WorkspaceFilesException implements Exception {
  const WorkspaceFilesException(this.problem);

  final WorkspaceFilesProblem problem;

  @override
  String toString() => 'WorkspaceFilesException(${problem.name})';
}
