import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/models/subagent.dart';
import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/acp_domain_events.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/acp_v2_events.dart';
import 'package:agent_shell_mvp/workbench/chat_item.dart';
import 'package:agent_shell_mvp/workbench/task_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_v2_session.dart';

Future<void> delivered() => Future<void>.delayed(Duration.zero);

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeV2Session session;
  late TaskController task;

  MiniApp app() => MiniApp(
    id: 'agent',
    name: 'Agent',
    kind: MiniAppKind.acp,
    accentHex: '#7C3AED',
    acp: AcpSpec(
      transport: AcpTransportKind.websocket,
      target: 'ws://127.0.0.1:8799/agent',
    ),
  );

  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    session = FakeV2Session();
    task = TaskController(
      app: app(),
      sessionFactory: (app, target) async => session,
    );
  });

  tearDown(() async {
    await task.close();
  });

  test('prompt ACK is not completion and idle ends the turn once', () async {
    await task.connect();
    await task.send('hello');

    expect(
      task.busy,
      isTrue,
      reason: task.items.map((item) => item.text).join(' | '),
    );
    expect(task.sessionState, AcpDomainSessionState.running);
    expect(session.promptKeys, hasLength(1));
    expect(task.activePromptKey, session.promptKeys.single);

    session.emit(const AcpPromptAccepted('message-1'));
    await delivered();
    expect(task.busy, isTrue);
    expect(task.acceptedMessageId, 'message-1');
    expect(
      task.items
          .where((item) => item.kind == ChatItemKind.user)
          .single
          .messageId,
      'message-1',
    );

    session.emit(
      const AcpStateUpdate(sessionId: 'fake-session', state: 'running'),
    );
    await delivered();
    expect(task.sessionState, AcpDomainSessionState.running);

    session.emit(
      const AcpStateUpdate(
        sessionId: 'fake-session',
        state: 'idle',
        stopReason: 'end_turn',
      ),
    );
    await delivered();
    expect(task.busy, isFalse);
    expect(task.sessionState, AcpDomainSessionState.idle);
    expect(task.stopReason, 'end_turn');

    session.emit(const AcpTurnEnd());
    await delivered();
    expect(task.busy, isFalse);
    expect(task.stopReason, 'end_turn');
  });

  test(
    'requires_action keeps the turn open until idle closes approvals',
    () async {
      await task.connect();
      await task.send('run it');
      session.emit(
        const AcpStateUpdate(
          sessionId: 'fake-session',
          state: 'requires_action',
        ),
      );
      session.emit(
        const AcpV2PermissionRequest(
          id: 'perm-1',
          sessionId: 'fake-session',
          title: 'Run command',
          description: 'Runs the suite',
          subject: {'command': 'flutter test'},
          options: [
            AcpPermissionOption(id: 'allow', name: 'Allow', kind: 'allow_once'),
          ],
        ),
      );
      await delivered();

      expect(task.busy, isTrue);
      expect(task.sessionState, AcpDomainSessionState.requiresAction);
      expect(task.pendingApprovals, {'perm-1'});
      final permission = task.items.last;
      expect(permission.domainPermission?.subject?['command'], 'flutter test');

      session.emit(
        const AcpStateUpdate(
          sessionId: 'fake-session',
          state: 'idle',
          stopReason: 'cancelled',
        ),
      );
      await delivered();
      expect(task.busy, isFalse);
      expect(task.pendingApprovals, isEmpty);
      expect(permission.permissionClosed, isTrue);
    },
  );

  test('stop waits for idle cancelled confirmation', () async {
    await task.connect();
    await task.send('long task');
    await task.stop();

    expect(session.cancelCalls, 1);
    expect(task.cancelRequested, isTrue);
    expect(task.busy, isTrue);

    session.emit(
      const AcpStateUpdate(
        sessionId: 'fake-session',
        state: 'idle',
        stopReason: 'cancelled',
      ),
    );
    await delivered();
    expect(task.cancelRequested, isFalse);
    expect(task.busy, isFalse);
    expect(task.stopReason, 'cancelled');
  });

  test('replay_complete releases the history gate', () async {
    await task.connect(
      selection: const WorkspaceSelection(
        cwd: '/work/project',
        workspaceName: 'project',
        sessionId: 'fake-session',
      ),
    );
    expect(task.loadingHistory, isTrue);
    expect(task.canSend, isFalse);

    session.emit(const AcpReplayComplete('fake-session'));
    await delivered();
    expect(task.loadingHistory, isFalse);
    expect(task.canSend, isTrue);
  });

  test('message upserts and chunks share one stable transcript item', () async {
    await task.connect();
    session.emit(
      const AcpMessageUpsert(
        sessionId: 'fake-session',
        messageId: 'message-1',
        role: AcpMessageRole.agent,
        content: [
          {'type': 'text', 'text': 'A'},
        ],
        contentProvided: true,
      ),
    );
    await delivered();
    session.emit(
      const AcpMessageChunk(
        sessionId: 'fake-session',
        messageId: 'message-1',
        role: AcpMessageRole.agent,
        content: {'type': 'text', 'text': 'B'},
      ),
    );
    await settle();

    final message = task.items
        .where((item) => item.messageId == 'message-1')
        .single;
    expect(message.kind, ChatItemKind.agent);
    expect(message.text, 'AB');

    session.emit(
      const AcpMessageUpsert(
        sessionId: 'fake-session',
        messageId: 'message-1',
        role: AcpMessageRole.agent,
        content: [],
        contentProvided: false,
      ),
    );
    await delivered();
    expect(message.text, 'AB');

    session.emit(
      const AcpMessageUpsert(
        sessionId: 'fake-session',
        messageId: 'message-1',
        role: AcpMessageRole.agent,
        content: [],
        contentProvided: true,
      ),
    );
    await delivered();
    expect(message.text, isEmpty);
  });

  test(
    'tool content chunks and structured diffs remain on the tool item',
    () async {
      await task.connect();
      session.emit(
        const AcpToolCallUpsert(
          sessionId: 'fake-session',
          toolCallId: 'tool-1',
          raw: {'toolCallId': 'tool-1'},
          title: 'Patch files',
          status: 'in_progress',
          contentProvided: true,
          content: [
            {
              'type': 'diff',
              'changes': [
                {'operation': 'modify', 'path': '/work/a.dart'},
              ],
              'patch': '@@ -1 +1 @@',
            },
          ],
        ),
      );
      session.emit(
        const AcpToolCallContentChunk(
          sessionId: 'fake-session',
          toolCallId: 'tool-1',
          content: {
            'type': 'content',
            'content': {'type': 'text', 'text': 'working'},
          },
        ),
      );
      await delivered();

      final tool = task.items
          .where(
            (item) => item.kind == ChatItemKind.tool && item.toolId == 'tool-1',
          )
          .single;
      expect(tool.status, 'inProgress');
      expect(tool.structuredDiffs.single.patch, '@@ -1 +1 @@');
      expect(tool.toolTexts, ['working']);
      expect(tool.toolContent, hasLength(2));
    },
  );

  test('terminal snapshots replace output and chunks append it', () async {
    await task.connect();
    session.emit(
      const AcpTerminalUpdate(
        sessionId: 'fake-session',
        terminalId: 'term-1',
        raw: {
          'terminalId': 'term-1',
          'command': 'flutter test',
          'cwd': '/work/project',
          'output': {'data': 'c25uYXBzaG90'},
        },
        command: 'flutter test',
        cwd: '/work/project',
        output: [115, 110, 97, 112, 115, 104, 111, 116],
        outputProvided: true,
      ),
    );
    session.emit(
      const AcpTerminalOutputChunk(
        sessionId: 'fake-session',
        terminalId: 'term-1',
        data: [33],
      ),
    );
    await delivered();

    final terminal = task.items
        .where((item) => item.kind == ChatItemKind.terminal)
        .single;
    expect(terminal.terminalCommand, 'flutter test');
    expect(terminal.terminalCwd, '/work/project');
    expect(terminal.terminalOutput, [
      115,
      110,
      97,
      112,
      115,
      104,
      111,
      116,
      33,
    ]);

    session.emit(
      const AcpTerminalUpdate(
        sessionId: 'fake-session',
        terminalId: 'term-1',
        raw: {
          'terminalId': 'term-1',
          'output': {'data': 'ZG9uZQ=='},
          'exitStatus': {'exitCode': 0},
        },
        output: [100, 111, 110, 101],
        outputProvided: true,
        exitStatus: {'exitCode': 0},
        exitStatusProvided: true,
      ),
    );
    await delivered();
    expect(terminal.terminalOutput, [100, 111, 110, 101]);
    expect(terminal.terminalExitStatus?['exitCode'], 0);
  });

  test('background snapshots and child sessions stay visible', () async {
    await task.connect();
    session.emit(
      const AcpStateUpdate(
        sessionId: 'fake-session',
        state: 'idle',
        background: [
          {'type': 'terminal', 'terminalId': 'term-1'},
          {'type': 'subagent', 'sessionId': 'child-1'},
        ],
      ),
    );
    session.emit(
      const AcpSubagentUpdate(
        parentSessionId: 'fake-session',
        childSessionId: 'child-1',
        raw: {
          'sessionId': 'child-1',
          'title': 'Investigator',
          'description': 'Checks the failing test',
          'state': {'state': 'running'},
          'cwd': '/work/project',
        },
        title: 'Investigator',
        description: 'Checks the failing test',
        state: {'state': 'running'},
        cwd: '/work/project',
      ),
    );
    await delivered();

    final background = task.items
        .where((item) => item.kind == ChatItemKind.background)
        .single;
    expect(background.background, hasLength(2));
    final child = task.subagents.items.single;
    expect(child.sessionId, 'child-1');
    expect(child.title, 'Investigator');
    expect(child.status, SubagentStatus.running);
    expect(child.cwd, '/work/project');

    session.emit(
      const AcpStateUpdate(
        sessionId: 'fake-session',
        state: 'idle',
        background: [],
      ),
    );
    await delivered();
    expect(
      task.items.where((item) => item.kind == ChatItemKind.background),
      isEmpty,
    );
  });

  test(
    'plans keep their IDs and session info updates the task title',
    () async {
      await task.connect(
        selection: const WorkspaceSelection(
          cwd: '/work/project',
          workspaceName: 'project',
          sessionId: 'fake-session',
        ),
      );
      session.emit(
        const AcpPlanUpdate(
          sessionId: 'fake-session',
          planId: 'plan-a',
          type: 'items',
          entries: [
            AcpPlanEntry(content: 'Inspect', status: 'completed', priority: ''),
          ],
        ),
      );
      session.emit(
        const AcpPlanUpdate(
          sessionId: 'fake-session',
          planId: 'plan-b',
          type: 'markdown',
          markdown: '- Ship',
        ),
      );
      session.emit(
        const AcpSessionInfoUpdate(
          sessionId: 'fake-session',
          raw: {'sessionId': 'fake-session', 'title': 'Fix the build'},
          title: 'Fix the build',
        ),
      );
      await delivered();

      expect(task.planItems.map((item) => item.planId), ['plan-a', 'plan-b']);
      expect(task.planItems.last.text, '- Ship');
      expect(task.selection?.taskTitle, 'Fix the build');

      session.emit(
        const AcpPlanRemoved(sessionId: 'fake-session', planId: 'plan-a'),
      );
      await delivered();
      expect(task.planItems.map((item) => item.planId), ['plan-b']);
    },
  );

  test('closing a task closes the remote v2 session', () async {
    await task.connect();
    await task.close();
    expect(session.remoteClosed, isTrue);
  });
}
