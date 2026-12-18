import 'dart:async';
import 'dart:io';

import 'package:acp_dart/acp_dart.dart';
import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/services/step_session.dart';
import 'package:agent_shell_mvp/workbench/chat_item.dart';
import 'package:agent_shell_mvp/workbench/task_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_acp_agent.dart';
import 'support/fake_acp_v2_agent.dart';
import 'support/fake_agent_session.dart';
import 'support/fake_step_socket.dart';

/// Lets the events already sent reach the controller: a stream delivers on a
/// later turn of the event loop.
Future<void> delivered() => Future<void>.delayed(Duration.zero);

/// Lets streamed text reach the transcript as well: it is held back briefly.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

/// A session that remembers whether it was closed.
class TrackedSession extends FakeAgentSession {
  bool closed = false;

  @override
  Future<void> dispose() {
    closed = true;
    return super.dispose();
  }
}

/// A session that takes no prompt at all.
class RefusingSession extends FakeAgentSession {
  @override
  Future<void> sendPrompt(String text) async {
    throw Exception('no');
  }
}

const _bashRequest = AcpPermissionRequest(
  id: 'p1',
  toolName: 'Bash',
  options: [
    AcpPermissionOption(id: 'allow', name: 'Allow', kind: 'allow_once'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MiniApp agent({AcpTransportKind transport = AcpTransportKind.websocket}) =>
      MiniApp(
        id: 'agent',
        name: 'StepCode',
        kind: MiniAppKind.acp,
        accentHex: '#7C3AED',
        acp: AcpSpec(transport: transport, target: 'ws://127.0.0.1:8799/step'),
      );

  final created = <TaskController>[];
  late TrackedSession session;
  late TaskController task;
  late List<String> targets;
  var changes = 0;

  /// A controller under test; every one is closed when the test ends.
  TaskController use(TaskController next) {
    created.add(next);
    return task = next;
  }

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    secureStoreForTesting = MemorySecureStore();
    // The page would otherwise read the token file of the machine running it.
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    session = TrackedSession();
    targets = [];
    changes = 0;
    use(
      TaskController(
        app: agent(),
        sessionFactory: (app, target) async {
          targets.add(target ?? '');
          return session;
        },
      )..addListener(() => changes += 1),
    );
  });

  tearDown(() async {
    StepSession.debugSocketFactory = null;
    AcpSession.debugStreamFactory = null;
    secureStoreForTesting = null;
    BridgeCredentials.debugTokenFile = null;
    for (final controller in created.reversed) {
      await controller.close();
    }
    created.clear();
  });

  /// The entries after the first, which is always the "connected" line.
  List<ChatItem> body() => task.items.skip(1).toList();

  test('a stream of text becomes one entry and tells the listeners', () async {
    await task.connect();

    expect(task.connecting, isFalse);
    expect(task.session, same(session));
    expect(
      task.items.single.text,
      AppStrings.current.t(
        'acp.connectedSystem',
        args: {'agent': 'StepCode', 'session': 'fake-session'},
      ),
    );
    final before = changes;
    session.emit(const AcpTextChunk('Hel'));
    session.emit(const AcpTextChunk('lo'));
    await settle();

    expect(body().single.kind, ChatItemKind.agent);
    expect(body().single.text, 'Hello');
    expect(changes, greaterThan(before));
  });

  test('resuming a persisted session is labeled as resumed', () async {
    await task.connect(
      selection: const WorkspaceSelection(
        cwd: '/work/project',
        workspaceName: 'project',
        sessionId: 'fake-session',
      ),
    );

    expect(
      task.items.single.text,
      AppStrings.current.t(
        'acp.resumedSystem',
        args: {'session': 'fake-session'},
      ),
    );
  });

  test('ACP history replayed while opening reaches the transcript', () async {
    final (probe, probeStream) = FakeAcpV2Agent.pair();
    probe.negotiatedVersion = 1;
    FakeAcpAgent? fakeAgent;
    var opens = 0;
    AcpSession.debugStreamFactory = (spec, target) {
      opens++;
      if (opens == 1) return probeStream;
      final (made, stream) = FakeAcpAgent.pair();
      made.beforeNewSessionReply = () async {
        await made.connection.sessionUpdate(
          SessionNotification(
            sessionId: 's-1',
            update: UserMessageChunkSessionUpdate(
              content: TextContentBlock(type: 'text', text: 'old prompt'),
            ),
          ),
        );
        await made.connection.sessionUpdate(
          SessionNotification(
            sessionId: 's-1',
            update: AgentMessageChunkSessionUpdate(
              content: TextContentBlock(type: 'text', text: 'old reply'),
            ),
          ),
        );
      };
      fakeAgent = made;
      return stream;
    };
    addTearDown(() async {
      await probe.close();
      await fakeAgent?.close();
    });
    use(TaskController(app: agent()));

    await task.connect(
      selection: const WorkspaceSelection(
        cwd: '/work/project',
        workspaceName: 'project',
        sessionId: 's-1',
      ),
    );

    expect(
      task.items.where((item) => item.kind == ChatItemKind.user).single.text,
      'old prompt',
    );
    expect(
      task.items.where((item) => item.kind == ChatItemKind.agent).single.text,
      'old reply',
    );
    expect(opens, 2);
  });

  test('streamed text does not invalidate workspace panels', () async {
    await task.connect();
    final before = task.workspaceChanges.value;

    session.emit(const AcpTextChunk('Hel'));
    session.emit(const AcpTextChunk('lo'));
    await settle();

    expect(task.items.last.text, 'Hello');
    expect(task.workspaceChanges.value, before);

    session.emit(
      const AcpToolCall(
        toolCallId: 't1',
        title: 'Edit',
        status: 'completed',
        diffs: [AcpDiff(path: 'a.dart', newText: 'next')],
      ),
    );
    await delivered();
    expect(task.workspaceChanges.value, greaterThan(before));
  });

  test('stream and tool updates bump the render revision', () async {
    await task.connect();
    session.emit(const AcpTextChunk('a'));
    await settle();
    final item = task.items.last;
    final before = item.revision;

    session.emit(const AcpTextChunk('b'));
    await settle();
    expect(item.revision, greaterThan(before));

    session.emit(
      const AcpToolCall(
        toolCallId: 't1',
        title: 'Edit',
        status: 'inProgress',
        rawInput: {'path': 'a.dart'},
      ),
    );
    await delivered();
    final tool = task.items.last;
    final toolBefore = tool.revision;
    session.emit(
      const AcpToolCall(
        toolCallId: 't1',
        title: '',
        status: 'completed',
        partial: true,
      ),
    );
    await delivered();
    expect(tool.revision, greaterThan(toolBefore));
  });

  test('a thought, a tool call and its outcome keep their order', () async {
    await task.connect();
    session.emit(const AcpThoughtChunk('Let me look'));
    await settle();
    session.emit(
      const AcpToolCall(
        toolCallId: 't1',
        title: 'Edit',
        status: 'inProgress',
        rawInput: {'path': 'a.dart'},
      ),
    );
    // A status-only update must not erase what the first call carried.
    session.emit(
      const AcpToolCall(
        toolCallId: 't1',
        title: '',
        status: 'completed',
        partial: true,
      ),
    );
    session.emit(const AcpTextChunk('Done'));
    await settle();

    expect(body().map((item) => item.kind), [
      ChatItemKind.thought,
      ChatItemKind.tool,
      ChatItemKind.agent,
    ]);
    final tool = body()[1];
    expect(tool.status, 'completed');
    expect(tool.title, 'Edit');
    expect(tool.rawInput, {'path': 'a.dart'});
  });

  test('a request waits for the user until it is answered', () async {
    await task.connect();
    session.emit(_bashRequest);
    await delivered();

    expect(task.pendingApprovals, {'p1'});
    final item = body().single;
    expect(item.kind, ChatItemKind.permission);

    await task.respondPermission(item, _bashRequest.options.single);
    expect(item.resolvedOption, 'Allow');
    expect(task.pendingApprovals, isEmpty);
  });

  test('a request the agent gave up on is over, and holds nothing', () async {
    await task.connect();
    await task.send('run it');
    session.emit(_bashRequest);
    await delivered();
    expect(task.canSuspend, isFalse);

    // Nobody answered in time, and the agent says it went on without the tool.
    session.emit(
      const AcpTextChunk('permission request timed out or was denied'),
    );
    session.emit(const AcpPermissionClosed('p1'));
    await delivered();

    final asked = body()
        .where((item) => item.kind == ChatItemKind.permission)
        .single;
    expect(asked.permissionClosed, isTrue);
    expect(asked.resolvedOption, isNull, reason: 'nobody chose anything');
    expect(task.pendingApprovals, isEmpty);

    // The turn still runs; once it is over the task can be set aside.
    expect(task.canSuspend, isFalse);
    session.emit(const AcpTurnEnd());
    await delivered();
    expect(task.canSuspend, isTrue);

    // An answer now would reach a request that is over: it is not sent.
    await task.respondPermission(asked, _bashRequest.options.single);
    expect(asked.resolvedOption, isNull);
  });

  test('the end of a turn ends what still waited for the user', () async {
    await task.connect();
    await task.send('run it');
    session.emit(_bashRequest);
    // Stopped while the request was up, or the agent went on without waiting.
    session.emit(const AcpTurnEnd());
    await delivered();

    expect(task.busy, isFalse);
    expect(task.pendingApprovals, isEmpty);
    final asked = body().last;
    expect(asked.kind, ChatItemKind.permission);
    expect(asked.permissionClosed, isTrue);
  });

  test('a request still waiting when the session goes is over too', () async {
    await task.connect();
    session.emit(_bashRequest);
    session.emit(const AcpDisconnected());
    await delivered();

    expect(task.pendingApprovals, isEmpty);
    expect(
      body()
          .where((item) => item.kind == ChatItemKind.permission)
          .single
          .permissionClosed,
      isTrue,
    );
  });

  test('a failure ends the turn and drops what waited for the user', () async {
    await task.connect();
    await task.send('run it');
    expect(task.busy, isTrue);
    session.emit(_bashRequest);
    session.emit(const AcpFailure('boom'));
    await delivered();

    expect(task.busy, isFalse);
    expect(task.pendingApprovals, isEmpty);
    expect(body().last.kind, ChatItemKind.error);
    expect(body().last.text, 'boom');
  });

  test('sending adds the entry and hands the text to the agent', () async {
    await task.connect();
    await task.send('  hi  ');

    expect(session.prompts, ['hi']);
    expect(body().last.kind, ChatItemKind.user);
    expect(body().last.text, 'hi');
    expect(task.busy, isTrue);

    session.emit(const AcpTurnEnd());
    await delivered();
    expect(task.busy, isFalse);
  });

  test('a prompt the agent will not take is said in the transcript', () async {
    use(
      TaskController(
        app: agent(),
        sessionFactory: (app, target) async => RefusingSession(),
      ),
    );
    await task.connect();
    await task.send('hi');

    expect(task.busy, isFalse);
    expect(body().last.kind, ChatItemKind.error);
    expect(
      body().last.text,
      AppStrings.current.t(
        'acp.sendFailed',
        args: {'error': Exception('no').toString()},
      ),
    );
  });

  test(
    'usage of a turn is summed while the context size is replaced',
    () async {
      await task.connect();
      session.emit(
        const AcpTurnUsage(
          inputTokens: 10,
          outputTokens: 5,
          totalTokens: 15,
          cachedReadTokens: 4,
        ),
      );
      session.emit(
        const AcpTurnUsage(
          inputTokens: 7,
          outputTokens: 3,
          totalTokens: 10,
          thoughtTokens: 2,
        ),
      );
      session.emit(const AcpUsage(used: 25, size: 200));
      session.emit(const AcpUsage(used: 35, size: 200));
      await delivered();

      expect(task.turnInput, 17);
      expect(task.turnOutput, 8);
      expect(task.turnTotal, 25);
      expect(task.turnCachedRead, 4);
      expect(task.turnThought, 2);
      expect(task.usage?.used, 35);
    },
  );

  test(
    'the transcript leaves out whole turns once it is over budget',
    () async {
      await task.connect();
      for (var i = 0; i < 520; i++) {
        session.emit(AcpUserText('question $i'));
        session.emit(const AcpTextChunk('answer'));
        session.emit(const AcpTurnEnd());
      }
      await settle();

      // The notice that counts what was left out sits on top of the budget.
      expect(
        task.items.length,
        lessThanOrEqualTo(TaskController.maxTranscriptItems + 1),
      );
      expect(task.omittedItems, greaterThan(0));
      // The notice opens the transcript and counts every entry left out.
      expect(task.items.first.kind, ChatItemKind.system);
      expect(
        task.items.first.text,
        AppStrings.current.t(
          'acp.transcriptTrimmed',
          args: {'count': task.omittedItems},
        ),
      );
      // What is left starts at a turn, never in the middle of one.
      expect(task.items[1].kind, ChatItemKind.user);
    },
  );

  test('a request that still waits survives a turn too big to keep', () async {
    await task.connect();
    await task.send('a big turn');
    for (var i = 0; i < 600; i++) {
      session.emit(
        AcpToolCall(toolCallId: 't$i', title: 'Step $i', status: 'completed'),
      );
    }
    session.emit(_bashRequest);
    await delivered();

    expect(
      task.items.length,
      lessThanOrEqualTo(TaskController.maxTranscriptItems + 1),
    );
    expect(body().last.kind, ChatItemKind.permission);
    expect(task.pendingApprovals, {'p1'});
  });

  test('what the agent changed is read off the transcript', () async {
    await task.connect();
    session.emit(
      const AcpToolCall(
        toolCallId: 'edit-1',
        title: 'Edit a.dart',
        status: 'completed',
        diffs: [AcpDiff(path: 'a.dart', oldText: 'x', newText: 'y')],
      ),
    );
    await delivered();
    final files = task.workspaceSnapshot.files;
    expect(files.single.path, 'a.dart');
    expect(files.single.additions, 1);
    expect(files.single.removals, 1);

    // The same file edited again is still one entry, with the latest text.
    session.emit(
      const AcpToolCall(
        toolCallId: 'edit-2',
        title: 'Edit a.dart',
        status: 'completed',
        diffs: [AcpDiff(path: 'a.dart', oldText: 'y', newText: 'z')],
      ),
    );
    await delivered();
    expect(task.workspaceSnapshot.files.single.newText, 'z');
    expect(task.operations.map((operation) => operation.title), [
      'Edit a.dart',
      'Edit a.dart',
    ]);
  });

  test('a refused token is told apart from a plain failure', () async {
    use(
      TaskController(
        app: agent(),
        sessionFactory: (app, target) async => throw const WebSocketException(
          "Connection to 'http://127.0.0.1:8799/step' was not upgraded to "
          'websocket, HTTP status code: 401',
        ),
      ),
    );
    await task.connect();

    expect(task.connecting, isFalse);
    expect(task.authRejected, isTrue);
    expect(task.error, AppStrings.current.t('acp.errorBridgeToken'));
  });

  test(
    'an attempt superseded on the way hands its session over to be closed',
    () async {
      final first = TrackedSession();
      final late = Completer<AgentSession>();
      var attempts = 0;
      use(
        TaskController(
          app: agent(),
          sessionFactory: (app, target) async {
            attempts += 1;
            return attempts == 1 ? late.future : session;
          },
        ),
      );

      final older = task.connect();
      final newer = task.connect();
      late.complete(first);
      await newer;
      await older;

      expect(task.session, same(session));
      expect(first.closed, isTrue);
      expect(session.closed, isFalse);
    },
  );

  test(
    'a StepCode start is called slow once it has outlasted the wait',
    () async {
      final ready = Completer<AgentSession>();
      use(
        TaskController(
          app: agent(transport: AcpTransportKind.step),
          sessionFactory: (app, target) => ready.future,
          slowStartAfter: const Duration(milliseconds: 20),
        ),
      );

      final connecting = task.connect();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(task.slowStart, isTrue);

      ready.complete(session);
      await connecting;
      expect(task.slowStart, isFalse);
      expect(task.connecting, isFalse);
    },
  );

  test('what StepCode reported while starting opens the transcript', () async {
    StepSession.debugSocketFactory = (url, headers) async =>
        FakeStepSocket()..answerInitialize();
    use(TaskController(app: agent(transport: AcpTransportKind.step)));

    await task.connect();

    expect(task.session, isA<StepSession>());
    expect(task.items.single.kind, ChatItemKind.notice);
    expect(task.items.single.text, FakeStepSocket.missingServer);
  });

  test('resumed Step history is flushed before a new turn can start', () async {
    final socket = FakeStepSocket()..answerInitialize(notices: const []);
    final answer = socket.onSend;
    socket.onSend = (frame) {
      answer?.call(frame);
      if (frame['method'] == 'session.messages') {
        socket.respond(frame['id'] as String, {
          'messages': [
            {
              'type': 'user',
              'message': {'content': 'old prompt'},
            },
            {
              'type': 'assistant',
              'message': {'content': 'old reply'},
            },
          ],
        });
      }
    };
    StepSession.debugSocketFactory = (url, headers) async => socket;
    use(TaskController(app: agent(transport: AcpTransportKind.step)));

    await task.connect(
      selection: const WorkspaceSelection(
        cwd: '/work/project',
        workspaceName: 'project',
        sessionId: 's-1',
      ),
    );

    expect(task.items.map((item) => item.text), ['old prompt', 'old reply']);
  });

  test('opening another task starts from an empty transcript', () async {
    final second = TrackedSession();
    use(
      TaskController(
        app: agent(),
        sessionFactory: (app, target) async {
          targets.add(target ?? '');
          return targets.length == 1 ? session : second;
        },
      ),
    );
    await task.connect();
    await task.send('hi');
    session.emit(const AcpUsage(used: 5, size: 100));
    await delivered();

    await task.open(
      const WorkspaceSelection(
        cwd: '/work/project',
        workspaceName: 'project',
        sessionId: 's-1',
      ),
    );

    expect(session.closed, isTrue);
    expect(task.session, same(second));
    expect(body(), isEmpty);
    expect(task.usage, isNull);
    expect(task.busy, isFalse);
    expect(task.selection?.sessionId, 's-1');
    expect(targets.last, contains('cwd='));
    expect(targets.last, contains('session=s-1'));
  });

  test('closing ends the session and nothing is left running', () async {
    await task.connect();
    await task.send('hi');
    session.emit(const AcpTextChunk('half a sen'));

    await task.close();

    expect(session.closed, isTrue);
    expect(task.canSend, isFalse);
  });
}
