import 'dart:convert';
import 'dart:io';

import 'package:agent_shell_mvp/services/workspace_files.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/workbench_harness.dart';

/// What the bridge says of a workspace's files over HTTP, and what each
/// refusal becomes.
void main() {
  late HttpServer server;
  late String target;

  /// What the bridge answers, one per request, in order.
  late List<(int, Object?)> replies;

  /// The requests as they were made.
  late List<Uri> asked;

  setUp(() async {
    prepareWorkbenchTest();
    replies = [];
    asked = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    target = 'ws://127.0.0.1:${server.port}/step';
    server.listen((request) async {
      asked.add(request.uri);
      final (status, body) = replies.isEmpty
          ? (404, null)
          : replies.removeAt(0);
      request.response.statusCode = status;
      if (body != null) request.response.write(jsonEncode(body));
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    endWorkbenchTest();
  });

  Future<WorkspaceFilesProblem> refusal({
    bool reading = false,
    String path = 'a.dart',
  }) async {
    try {
      if (reading) {
        await WorkspaceFilesClient.read(
          target,
          agent: 'step',
          cwd: '/w/one',
          path: path,
        );
      } else {
        await WorkspaceFilesClient.list(
          target,
          agent: 'step',
          cwd: '/w/one',
          path: path,
        );
      }
    } on WorkspaceFilesException catch (error) {
      return error.problem;
    }
    fail('the bridge refused, and the client did not say so');
  }

  test(
    'a folder is listed as the bridge lists it, of the agent asked for',
    () async {
      replies.add((
        200,
        {
          'ok': true,
          'path': 'lib',
          'entries': [
            {'name': 'shell', 'kind': 'dir'},
            {'name': 'main.dart', 'kind': 'file', 'size': 2841},
            {'name': 'odd', 'kind': 'socket'},
            'broken',
          ],
        },
      ));

      final entries = await WorkspaceFilesClient.list(
        target,
        agent: 'step',
        cwd: '/w/one',
        path: 'lib',
      );

      expect(asked.single.path, '/files');
      expect(asked.single.queryParameters, {
        'agent': 'step',
        'cwd': '/w/one',
        'path': 'lib',
      });
      expect(entries.map((entry) => entry.name), ['shell', 'main.dart', 'odd']);
      expect(entries.map((entry) => entry.kind), [
        WorkspaceFileKind.dir,
        WorkspaceFileKind.file,
        WorkspaceFileKind.file,
      ]);
      expect(entries[1].size, 2841);
    },
  );

  test(
    'a file is read as text, or said to be none, or said to be cut',
    () async {
      replies.add((
        200,
        {
          'ok': true,
          'path': 'lib/main.dart',
          'size': 28,
          'truncated': false,
          'binary': false,
          'content': 'void main() {}\n',
        },
      ));
      final text = await WorkspaceFilesClient.read(
        target,
        agent: 'step',
        cwd: '/w/one',
        path: 'lib/main.dart',
      );
      expect(asked.single.path, '/file');
      expect(text.content, 'void main() {}\n');
      expect(text.size, 28);
      expect(text.binary, isFalse);
      expect(text.truncated, isFalse);

      replies.add((
        200,
        {'path': 'a.png', 'size': 900, 'truncated': false, 'binary': true},
      ));
      final image = await WorkspaceFilesClient.read(
        target,
        agent: 'step',
        cwd: '/w/one',
        path: 'a.png',
      );
      expect(image.binary, isTrue);
      expect(image.content, isEmpty);

      replies.add((
        200,
        {'path': 'big.log', 'size': 3 << 20, 'truncated': true, 'content': 'x'},
      ));
      final cut = await WorkspaceFilesClient.read(
        target,
        agent: 'step',
        cwd: '/w/one',
        path: 'big.log',
      );
      expect(cut.truncated, isTrue);
      expect(cut.binary, isFalse);
    },
  );

  test('each refusal becomes what to do about it', () async {
    replies.addAll([
      (403, {'ok': false, 'error': 'not a workspace of this agent'}),
      (401, {'ok': false, 'error': 'bridge token required'}),
      (401, {'ok': false, 'error': 'invalid bridge token'}),
      (404, {'ok': false, 'error': 'not found'}),
      // A bridge from before there were files says nothing at all.
      (404, null),
      (504, {'ok': false, 'error': 'agent plugin did not answer'}),
      (500, {'ok': false, 'error': 'internal error'}),
      (200, 'not an object'),
    ]);

    expect(await refusal(), WorkspaceFilesProblem.notWorkspace);
    expect(await refusal(), WorkspaceFilesProblem.unauthorized);
    expect(await refusal(), WorkspaceFilesProblem.unauthorized);
    expect(await refusal(reading: true), WorkspaceFilesProblem.notFound);
    expect(await refusal(reading: true), WorkspaceFilesProblem.unavailable);
    expect(await refusal(), WorkspaceFilesProblem.unavailable);
    expect(await refusal(reading: true), WorkspaceFilesProblem.failed);
    expect(await refusal(reading: true), WorkspaceFilesProblem.failed);
  });

  test('a bridge that is not there is said to be unavailable', () async {
    await server.close(force: true);
    expect(
      await refusal(),
      WorkspaceFilesProblem.unavailable,
      reason: 'nothing answers where the bridge should be',
    );
  });
}
