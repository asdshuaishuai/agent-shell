import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../agent_avatar.dart';
import '../../ui/app_widgets.dart';
import '../task_controller.dart';
import '../task_registry.dart';
import '../views/code_highlighter.dart';
import '../views/conversation_view.dart';
import '../workbench_actions.dart';

export '../views/conversation_view.dart' show TranscriptPlace;

/// What every conversation needs besides its task: the highlighting the
/// transcript shares, what the user typed to a task and has not sent, and
/// where each transcript was left.
class TranscriptResources {
  const TranscriptResources({
    required this.highlighter,
    required this.draftFor,
    required this.placeFor,
  });

  final CodeHighlighter highlighter;
  final TextEditingController Function(String taskId) draftFor;
  final TranscriptPlace Function(String taskId) placeFor;
}

/// The conversation of [entry], following its task.
///
/// It can stand wherever there is room for it, one beside another: each
/// keeps its own place, see [ConversationView].
Widget conversationFor(
  TaskEntry entry, {
  required TranscriptResources resources,
  required WorkbenchActions actions,
  required bool wide,
  required ConversationOverlays overlays,
  bool composer = true,
  ValueChanged<String>? onOpenDiff,
}) {
  final controller = entry.controller;
  return ConversationView(
    key: ValueKey('conversation-${entry.id}'),
    controller: controller,
    highlighter: resources.highlighter,
    input: resources.draftFor(entry.id),
    place: resources.placeFor(entry.id),
    wide: wide,
    composer: composer,
    overlays: overlays,
    onRetry: () => unawaited(actions.retry(entry)),
    onUpdateToken: () => unawaited(actions.updateToken(entry)),
    onOpenSubagent: (subagent) => actions.showSubagent(entry, subagent),
    onShowAllSubagents: () => actions.showAllSubagents(entry),
    onShowSettings: () => actions.showSettings(entry),
    onOpenDiff: onOpenDiff,
  );
}

/// Where the task is working, as the status bar says it: its workspace and
/// task when the agent has such a thing, else the folder or the host its
/// session lives on.
String? taskLocation(TaskController controller) {
  final selection = controller.selection;
  if (selection != null) {
    if (selection.sessionId == null || selection.isNewTask) {
      return selection.workspaceName;
    }
    return '${selection.workspaceName} · '
        '${selection.taskTitle ?? selection.sessionId}';
  }
  final spec = controller.app.acp;
  final target = spec?.target;
  final uri = target == null ? null : Uri.tryParse(target);
  if (uri == null || uri.host.isEmpty) return spec?.cwd ?? target;
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

/// What the main area says when the workbench has no task to show.
class WorkbenchEmpty extends StatelessWidget {
  const WorkbenchEmpty({
    super.key,
    required this.agents,
    required this.onNewTask,
    required this.onAgent,
  });

  /// The agents a task can be started of; the first is the one offered.
  final List<MiniApp> agents;
  final VoidCallback onNewTask;
  final ValueChanged<MiniApp> onAgent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final agent = agents.isEmpty ? null : agents.first;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (agent != null)
              AgentAvatar(agent: agent, size: 56)
            else
              const ShellMark(size: 48),
            const SizedBox(height: 18),
            Text(s.t('workbench.noTasks'), style: theme.textTheme.titleLarge),
            const SizedBox(height: 6),
            Text(
              s.t('workbench.noTasksBody'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
              ),
            ),
            const SizedBox(height: 20),
            if (agent != null)
              FilledButton.icon(
                onPressed: onNewTask,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(s.t('sidebar.newTask')),
              ),
            if (agents.length > 1) ...[
              const SizedBox(height: 26),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final other in agents.skip(1))
                    ActionChip(
                      avatar: AgentAvatar(agent: other, size: 22),
                      label: Text(other.name),
                      onPressed: () => onAgent(other),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
