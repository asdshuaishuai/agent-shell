import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/workbench/chat_item.dart';
import 'package:agent_shell_mvp/workbench/task_registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';

/// Lets the events already sent reach a controller.
Future<void> delivered() => Future<void>.delayed(Duration.zero);

/// Waits until [condition] holds, for sessions that connect on their own.
Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await delivered();
  }
  expect(condition(), isTrue, reason: 'the condition was not reached in time');
}

class TrackedSession extends FakeAgentSession {
  TrackedSession([String? sessionId = 'fake-session']) {
    this.sessionId = sessionId;
  }

  bool closed = false;

  @override
  Future<void> dispose() {
    closed = true;
    return super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MiniApp agent(String id, {AcpTransportKind? transport}) => MiniApp(
    id: id,
    name: id,
    kind: MiniAppKind.acp,
    accentHex: '#7C3AED',
    acp: AcpSpec(
      transport: transport ?? AcpTransportKind.websocket,
      target: 'ws://127.0.0.1:8799/step',
    ),
  );

  late List<TrackedSession> opened;
  late List<String> targets;
  late TaskRegistry registry;

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    secureStoreForTesting = MemorySecureStore();
    BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
    opened = [];
    targets = [];
    registry = TaskRegistry(
      sessionFactory: (app, target) async {
        targets.add('${app.id} ${target ?? ''}');
        final session = TrackedSession('s-${opened.length + 1}');
        opened.add(session);
        return session;
      },
    );
  });

  tearDown(() async {
    secureStoreForTesting = null;
    BridgeCredentials.debugTokenFile = null;
    await registry.closeAll();
  });

  AcpPermissionRequest request(String id) => AcpPermissionRequest(
    id: id,
    toolName: 'Bash',
    options: const [
      AcpPermissionOption(id: 'allow', name: 'Allow', kind: 'allow_once'),
      AcpPermissionOption(id: 'reject', name: 'Reject', kind: 'reject_once'),
    ],
  );

  /// An agent whose bridge is asked about workspaces, like StepCode's.
  final step = agent('step', transport: AcpTransportKind.step);

  test('opening a task puts it in front and starts its session', () async {
    final entry = await registry.open(step);

    expect(registry.tasks, [entry]);
    expect(registry.active, same(entry));
    expect(entry.controller.connecting, isTrue);
    await until(() => entry.controller.session != null);
    expect(entry.controller.connecting, isFalse);
    expect(entry.title, 'step', reason: 'no workspace known yet');
  });

  test('a task already open is found by its workspace and task', () async {
    const selection = WorkspaceSelection(
      cwd: '/w',
      workspaceName: 'project',
      sessionId: 's-1',
    );
    final entry = await registry.open(step, selection: selection);
    await until(() => entry.controller.session != null);

    expect(registry.find(step, selection), same(entry));
    expect(
      registry.find(
        step,
        const WorkspaceSelection(cwd: '/w', workspaceName: 'project'),
      ),
      isNull,
    );
    expect(entry.title, 'project');
  });

  test(
    'the task unattended longest gives up its session at the limit',
    () async {
      final first = await registry.open(step);
      final second = await registry.open(step);
      await until(
        () =>
            first.controller.session != null &&
            second.controller.session != null,
      );
      registry.activate(first.id);

      final third = await registry.open(step);
      await until(() => third.controller.session != null);

      expect(registry.defaultMaxHosts, 2);
      expect(first.controller.suspended, isFalse);
      expect(second.controller.suspended, isTrue);
      expect(second.controller.session, isNull);
      expect(third.controller.session, isNotNull);
    },
  );

  test(
    'a task in sight keeps its session while one out of sight can give one up',
    () async {
      registry.noteMaxHosts(TaskRegistry.agentIdOf(step), 3);
      final beside = await registry.open(step);
      final hidden = await registry.open(step);
      final front = await registry.open(step);
      await until(
        () => registry.tasks.every((entry) => entry.controller.session != null),
      );
      // Shown beside the one in front, and used before the one out of sight.
      registry.besideId = beside.id;

      final fourth = await registry.open(step);
      await until(() => fourth.controller.session != null);

      expect(hidden.controller.suspended, isTrue);
      expect(beside.controller.suspended, isFalse);
      expect(front.controller.suspended, isFalse);

      // Only a task in sight can give one up: the one left longest does.
      await registry.close(hidden.id);
      await front.controller.send('still running');
      final fifth = await registry.open(step);
      await until(() => fifth.controller.session != null);
      expect(front.controller.suspended, isFalse, reason: 'running');
      expect(beside.controller.suspended, isTrue);
    },
  );

  test('a running turn keeps its session, whoever is older', () async {
    final first = await registry.open(step);
    await until(() => first.controller.session != null);
    await first.controller.send('keep running');
    final second = await registry.open(step);
    await until(() => second.controller.session != null);
    registry.activate(first.id);

    await registry.open(step);
    await delivered();

    expect(first.controller.busy, isTrue);
    expect(first.controller.suspended, isFalse);
    expect(second.controller.suspended, isTrue);
  });

  test('a request waiting for the user keeps its session', () async {
    final first = await registry.open(step);
    final second = await registry.open(step);
    await until(
      () =>
          first.controller.session != null && second.controller.session != null,
    );
    (first.controller.session as TrackedSession).emit(
      const AcpPermissionRequest(id: 'p1', toolName: 'Bash', options: []),
    );
    await until(() => first.controller.pendingApprovals.isNotEmpty);
    registry.activate(second.id);

    await registry.open(step);
    await delivered();

    expect(first.controller.canSuspend, isFalse);
    expect(first.controller.suspended, isFalse);
    expect(second.controller.suspended, isTrue);
  });

  test('nobody gives up a session when nobody can', () async {
    final first = await registry.open(step);
    await until(() => first.controller.session != null);
    await first.controller.send('one');
    final second = await registry.open(step);
    await until(() => second.controller.session != null);
    await second.controller.send('two');

    final third = await registry.open(step);

    expect(first.controller.suspended, isFalse);
    expect(second.controller.suspended, isFalse);
    // The third connects anyway; a bridge that is full refuses it, and the
    // task shows that with a way to retry.
    expect(third.controller.suspended, isFalse);
  });

  test(
    'what the bridge said about its capacity wins over the default',
    () async {
      registry.noteMaxHosts(TaskRegistry.agentIdOf(step), 3);
      final entries = [
        await registry.open(step),
        await registry.open(step),
        await registry.open(step),
      ];
      await until(
        () => entries.every((entry) => entry.controller.session != null),
      );

      expect(
        entries.every((entry) => !entry.controller.suspended),
        isTrue,
        reason: 'three fit',
      );

      final fourth = await registry.open(step);
      await until(() => fourth.controller.session != null);

      expect(fourth.controller.suspended, isFalse);
      expect(
        registry.tasks.where((entry) => entry.controller.suspended).length,
        1,
      );
    },
  );

  test(
    'a suspended task gets its session back when it comes in front',
    () async {
      const selection = WorkspaceSelection(
        cwd: '/w',
        workspaceName: 'project',
        sessionId: 's-1',
      );
      final first = await registry.open(step, selection: selection);
      final second = await registry.open(step);
      await until(
        () =>
            first.controller.session != null &&
            second.controller.session != null,
      );
      registry.activate(second.id);
      await registry.open(step);
      await until(() => first.controller.suspended);
      targets.clear();

      registry.activate(first.id);
      await until(() => first.controller.session != null);

      expect(first.controller.suspended, isFalse);
      expect(first.controller.selection?.sessionId, 's-1');
      expect(targets.single, contains('session=s-1'));
    },
  );

  test('tasks of other agents do not count against this one', () async {
    final one = await registry.open(step);
    final two = await registry.open(step);
    await until(
      () => one.controller.session != null && two.controller.session != null,
    );

    await registry.open(agent('other'));
    await delivered();

    expect(one.controller.suspended, isFalse);
    expect(two.controller.suspended, isFalse);
    expect(registry.tasks, hasLength(3));
  });

  test('closing the task in front brings the next one forward', () async {
    final first = await registry.open(step);
    final second = await registry.open(step);
    final third = await registry.open(step);

    await registry.close(third.id);
    expect(registry.active, same(second));
    await registry.close(first.id);
    expect(registry.tasks, [second]);
    await registry.close(second.id);
    expect(registry.active, isNull);
    expect(registry.tasks, isEmpty);
  });

  test('closing ends the session of that task and no other', () async {
    final first = await registry.open(step);
    final second = await registry.open(step);
    await until(
      () =>
          first.controller.session != null && second.controller.session != null,
    );
    final firstSession = first.controller.session as TrackedSession;
    final secondSession = second.controller.session as TrackedSession;

    await registry.close(first.id);

    expect(firstSession.closed, isTrue);
    expect(secondSession.closed, isFalse);
  });

  test(
    'the registry speaks up for tabs and badges, and for the task in front',
    () async {
      var told = 0;
      registry.addListener(() => told += 1);
      final front = await registry.open(step);
      final behind = await registry.open(step);
      await until(
        () =>
            front.controller.session != null &&
            behind.controller.session != null,
      );
      registry.activate(front.id);
      final afterConnect = told;

      // What a task behind streams is its own view's business until it is in
      // front: nothing else shows it.
      (behind.controller.session as TrackedSession).emit(
        const AcpTextChunk('streaming text'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(told, afterConnect);

      // The task in front is told on all it says: its plan, its output and
      // its changes are shown in the panels around it.
      (front.controller.session as TrackedSession).emit(
        const AcpTextChunk('streaming text'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(told, greaterThan(afterConnect));
      final streamed = told;

      await behind.controller.send('a turn');
      expect(told, streamed + 1, reason: 'the tab shows that it runs');
    },
  );

  test('what the system shows counts the approvals of every task', () async {
    const channel = MethodChannel('agent_shell/live_activity');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final first = await registry.open(step);
    final second = await registry.open(step);
    await until(
      () =>
          first.controller.session != null && second.controller.session != null,
    );
    (first.controller.session as TrackedSession).emit(request('p1'));
    (second.controller.session as TrackedSession).emit(request('p2'));
    await until(
      () => calls.where((call) => call.method == 'showApproval').length == 2,
    );

    // One task answering its request must not hide the other's.
    final item = first.controller.items.firstWhere(
      (item) => item.kind == ChatItemKind.permission,
    );
    await first.controller.respondPermission(item, request('p1').options.last);
    for (var i = 0; i < 20; i++) {
      await delivered();
    }

    expect(calls.where((call) => call.method == 'clearApproval'), isEmpty);
    expect(
      (calls.last.arguments as Map)['count'],
      1,
      reason: 'the system is told what is left, over every task',
    );
  });

  test('closing the registry ends every task', () async {
    final first = await registry.open(step);
    final second = await registry.open(step);
    await until(
      () =>
          first.controller.session != null && second.controller.session != null,
    );
    final sessions = [
      first.controller.session as TrackedSession,
      second.controller.session as TrackedSession,
    ];

    await registry.closeAll();

    expect(sessions.every((session) => session.closed), isTrue);
    expect(registry.tasks, isEmpty);
  });
}
