import 'package:agent_shell_mvp/models/subagent.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/subagent_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  AcpToolCall taskCall({
    String id = 'tool-1',
    String title = 'Task',
    String status = 'inProgress',
    String? kind = 'task',
    Object? input,
    Object? output,
    List<String> texts = const [],
  }) {
    return AcpToolCall(
      toolCallId: id,
      title: title,
      status: status,
      kind: kind,
      rawInput:
          input ??
          const {
            'description': 'Audit the auth flow',
            'prompt': 'Read the auth module and report risks',
            'subagent_type': 'explore',
            'model': 'haiku',
          },
      rawOutput: output,
      texts: texts,
    );
  }

  test('detects a delegated Task tool call', () {
    final tracker = SubagentTracker();
    expect(tracker.apply(taskCall()), isTrue);

    final items = tracker.items;
    expect(items, hasLength(1));
    expect(items.first.id, 'tool-1');
    expect(items.first.title, 'Audit the auth flow');
    expect(items.first.status, SubagentStatus.running);
    expect(items.first.prompt, contains('Read the auth module'));
    expect(items.first.agentType, 'explore');
    expect(items.first.model, 'haiku');
  });

  test('merges status and result into the same subagent', () {
    final tracker = SubagentTracker()..apply(taskCall());
    tracker.apply(
      taskCall(
        status: 'completed',
        input: const {},
        output: const {'result': 'No critical issues found.'},
      ),
    );

    expect(tracker.items, hasLength(1));
    final item = tracker.items.first;
    expect(item.status, SubagentStatus.completed);
    expect(item.output, 'No critical issues found.');
    // Fields from the first update survive a status-only update.
    expect(item.prompt, contains('Read the auth module'));
  });

  test('merges a status-only update that omits kind and input', () {
    final tracker = SubagentTracker()..apply(taskCall());
    tracker.apply(
      const AcpToolCall(toolCallId: 'tool-1', title: '', status: 'completed'),
    );

    expect(tracker.items, hasLength(1));
    expect(tracker.items.first.status, SubagentStatus.completed);
    expect(tracker.items.first.title, 'Audit the auth flow');
    expect(tracker.items.first.prompt, contains('Read the auth module'));
  });

  test('accepts a delegate title without a task kind', () {
    final tracker = SubagentTracker();
    expect(
      tracker.apply(
        taskCall(
          title: 'Delegate to reviewer',
          kind: 'other',
          input: const {'prompt': 'Review the patch', 'agent_type': 'reviewer'},
        ),
      ),
      isTrue,
    );
    expect(tracker.items.first.agentType, 'reviewer');
  });

  test('caps retained subagents', () {
    final tracker = SubagentTracker();
    for (var i = 0; i < 60; i += 1) {
      tracker.apply(taskCall(id: 'tool-$i', status: 'completed'));
    }
    expect(tracker.items, hasLength(50));
  });

  test('ignores ordinary tool calls', () {
    final tracker = SubagentTracker();
    expect(
      tracker.apply(
        taskCall(title: 'Read main.dart', kind: 'read', input: const {}),
      ),
      isFalse,
    );
    expect(tracker.items, isEmpty);
  });
}
