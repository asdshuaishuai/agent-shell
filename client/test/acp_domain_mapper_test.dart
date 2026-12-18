import 'package:flutter_test/flutter_test.dart';

import 'package:agent_shell_mvp/services/acp_domain_events.dart';
import 'package:agent_shell_mvp/services/acp_domain_mapper.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/acp_v2_events.dart';

void main() {
  group('ACP v1 domain mapping', () {
    test(
      'text, thought, user and turn completion keep v1 streaming semantics',
      () {
        final text = mapAcpDomainEvent(
          const AcpTextChunk('answer'),
        ) as AcpDomainMessageChunk;
        expect(text.role, AcpDomainMessageRole.agent);
        expect(text.content, {'type': 'text', 'text': 'answer'});
        expect(text.messageId, isNull);

        final thought = mapAcpDomainEvent(
          const AcpThoughtChunk('thinking'),
        ) as AcpDomainMessageChunk;
        expect(thought.role, AcpDomainMessageRole.thought);
        expect(thought.content['text'], 'thinking');

        final user = mapAcpDomainEvent(
          const AcpUserText('question'),
        ) as AcpDomainMessageChunk;
        expect(user.role, AcpDomainMessageRole.user);
        expect(user.content['text'], 'question');

        final end =
            mapAcpDomainEvent(const AcpTurnEnd()) as AcpDomainStateUpdate;
        expect(end.state, AcpDomainSessionState.idle);
        expect(end.rawState, 'idle');
      },
    );

    test('tool patches retain content presence and structured v1 diffs', () {
      final update = mapAcpDomainEvent(
        const AcpToolCall(
          toolCallId: 'tool-1',
          title: 'Edit a.dart',
          status: 'in_progress',
          kind: 'edit',
          partial: true,
          contentProvided: true,
          diffs: [AcpDiff(path: 'a.dart', oldText: 'before', newText: 'after')],
          texts: ['done'],
        ),
      ) as AcpDomainToolCallUpdate;

      expect(update.toolCallId, 'tool-1');
      expect(update.partial, isTrue);
      expect(update.contentProvided, isTrue);
      expect(update.status, 'inProgress');
      expect(update.content, hasLength(2));
      expect(update.diffs.single.path, 'a.dart');
      expect(update.diffs.single.oldText, 'before');
      expect(update.diffs.single.newText, 'after');
      expect(update.diffs.single.changes, isNull);

      final omitted = mapAcpDomainEvent(
        const AcpToolCall(
          toolCallId: 'tool-2',
          title: '',
          status: '',
          partial: true,
        ),
      ) as AcpDomainToolCallUpdate;
      expect(omitted.contentProvided, isFalse);
      expect(omitted.content, isNull);
      expect(omitted.title, isNull);
      expect(omitted.status, isNull);
    });

    test('plans and permissions map into shared events', () {
      final plan = mapAcpDomainEvent(
        const AcpPlan([
          AcpPlanEntry(
            content: 'Run tests',
            status: 'in_progress',
            priority: 'high',
          ),
        ]),
      ) as AcpDomainPlanUpdate;
      expect(plan.planId, isNull);
      expect(plan.type, 'items');
      expect(plan.entries!.single.status, 'inProgress');

      final permission = mapAcpDomainEvent(
        const AcpPermissionRequest(
          id: 'perm-1',
          toolName: 'Bash',
          options: [
            AcpPermissionOption(id: 'allow', name: 'Allow', kind: 'allow_once'),
          ],
        ),
      ) as AcpDomainPermissionRequest;
      expect(permission.title, 'Bash');
      expect(permission.toolName, 'Bash');
      expect(permission.subject, isNull);
      expect(permission.options.single.id, 'allow');
    });
  });

  group('ACP v2 domain mapping', () {
    test('message upserts preserve IDs and omitted versus cleared content', () {
      final omitted = mapAcpDomainEvent(
        const AcpMessageUpsert(
          sessionId: 'session-1',
          messageId: 'message-1',
          role: AcpMessageRole.agent,
          content: [],
          contentProvided: false,
        ),
      ) as AcpDomainMessageUpsert;
      expect(omitted.sessionId, 'session-1');
      expect(omitted.messageId, 'message-1');
      expect(omitted.contentProvided, isFalse);
      expect(omitted.content, isEmpty);

      final cleared = mapAcpDomainEvent(
        const AcpMessageUpsert(
          sessionId: 'session-1',
          messageId: 'message-1',
          role: AcpMessageRole.agent,
          content: [],
          contentProvided: true,
        ),
      ) as AcpDomainMessageUpsert;
      expect(cleared.contentProvided, isTrue);
      expect(cleared.content, isEmpty);
    });

    test('state updates normalize action state and retain background work', () {
      final state = mapAcpDomainEvent(
        const AcpStateUpdate(
          sessionId: 'session-1',
          state: 'requires_action',
          stopReason: 'approval',
          background: [
            {'id': 'bg-1', 'status': 'running'},
          ],
        ),
      ) as AcpDomainStateUpdate;
      expect(state.state, AcpDomainSessionState.requiresAction);
      expect(state.rawState, 'requires_action');
      expect(state.stopReason, 'approval');
      expect(state.background!.single['id'], 'bg-1');
    });

    test(
      'tool diffs, content chunks and terminal bytes retain v2 semantics',
      () {
        final tool = mapAcpDomainEvent(
          const AcpToolCallUpsert(
            sessionId: 'session-1',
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
        ) as AcpDomainToolCallUpdate;
        expect(tool.status, 'inProgress');
        expect(tool.diffs.single.path, '/work/a.dart');
        expect(tool.diffs.single.changes!.single['operation'], 'modify');
        expect(tool.diffs.single.patch, '@@ -1 +1 @@');

        final chunk = mapAcpDomainEvent(
          const AcpToolCallContentChunk(
            sessionId: 'session-1',
            toolCallId: 'tool-1',
            content: {
              'type': 'content',
              'content': {'type': 'text', 'text': 'working'},
            },
          ),
        ) as AcpDomainToolContentChunk;
        expect(chunk.content['content']['text'], 'working');

        final terminal = mapAcpDomainEvent(
          const AcpTerminalUpdate(
            sessionId: 'session-1',
            terminalId: 'term-1',
            raw: {'terminalId': 'term-1'},
            output: [111, 107],
            outputProvided: true,
          ),
        ) as AcpDomainTerminalUpdate;
        expect(terminal.output, [111, 107]);
        expect(terminal.outputProvided, isTrue);

        final output = mapAcpDomainEvent(
          const AcpTerminalOutputChunk(
            sessionId: 'session-1',
            terminalId: 'term-1',
            data: [33],
          ),
        ) as AcpDomainTerminalOutputChunk;
        expect(output.data, [33]);
      },
    );

    test('plans, child sessions and session info keep stable identities', () {
      final plan = mapAcpDomainEvent(
        const AcpPlanUpdate(
          sessionId: 'session-1',
          planId: 'plan-1',
          type: 'items',
          entries: [
            AcpPlanEntry(
              content: 'Test',
              status: 'in_progress',
              priority: 'high',
            ),
          ],
        ),
      ) as AcpDomainPlanUpdate;
      expect(plan.planId, 'plan-1');
      expect(plan.entries!.single.status, 'inProgress');

      final removed = mapAcpDomainEvent(
        const AcpPlanRemoved(sessionId: 'session-1', planId: 'plan-1'),
      ) as AcpDomainPlanRemoved;
      expect(removed.planId, 'plan-1');

      final child = mapAcpDomainEvent(
        const AcpSubagentUpdate(
          parentSessionId: 'session-1',
          childSessionId: 'child-1',
          raw: {'sessionId': 'child-1'},
          title: 'Investigator',
          state: {'state': 'running'},
        ),
      ) as AcpDomainSubagentUpdate;
      expect(child.parentSessionId, 'session-1');
      expect(child.childSessionId, 'child-1');
      expect(child.normalizedState, 'running');

      final info = mapAcpDomainEvent(
        const AcpSessionInfoUpdate(
          sessionId: 'session-1',
          raw: {'sessionId': 'session-1'},
          title: 'Fix the build',
        ),
      ) as AcpDomainSessionInfoUpdate;
      expect(info.sessionId, 'session-1');
      expect(info.title, 'Fix the build');
    });

    test('permission subjects and prompt acknowledgements survive mapping', () {
      final permission = mapAcpDomainEvent(
        const AcpV2PermissionRequest(
          id: 'perm-1',
          sessionId: 'session-1',
          title: 'Run command',
          description: 'Runs the test suite',
          subject: {'command': 'flutter test'},
          options: [
            AcpPermissionOption(id: 'allow', name: 'Allow', kind: 'allow_once'),
          ],
        ),
      ) as AcpDomainPermissionRequest;
      expect(permission.sessionId, 'session-1');
      expect(permission.title, 'Run command');
      expect(permission.description, 'Runs the test suite');
      expect(permission.subject!['command'], 'flutter test');

      final accepted = mapAcpDomainEvent(
        const AcpPromptAccepted('message-1'),
      ) as AcpDomainPromptAccepted;
      expect(accepted.messageId, 'message-1');
    });

    test('unknown updates remain available as passthrough events', () {
      const update = AcpV2UnknownUpdate(
        sessionId: 'session-1',
        raw: {'sessionUpdate': 'future_update'},
      );
      final mapped = mapAcpDomainEvent(update) as AcpDomainPassthrough;
      expect(mapped.event, same(update));
    });
  });
}
