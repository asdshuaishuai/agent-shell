import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../ui/app_theme.dart';
import '../workspace_change.dart';
import 'pane_empty.dart';

/// The tool calls of the task in the order they ran, newest at the end.
///
/// Like a terminal, it stays at its end while operations arrive, unless the
/// user has scrolled up to read.
class OutputPane extends StatefulWidget {
  const OutputPane({super.key, required this.operations});

  final List<WorkspaceOperation> operations;

  @override
  State<OutputPane> createState() => _OutputPaneState();
}

class _OutputPaneState extends State<OutputPane> {
  final _scroll = ScrollController();
  bool _following = true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_readPosition);
  }

  @override
  void didUpdateWidget(covariant OutputPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The list is capped, so what tells a new call apart is the newest one.
    if (!_following ||
        identical(
          widget.operations.firstOrNull,
          oldWidget.operations.firstOrNull,
        )) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_following) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _readPosition() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    _following = position.maxScrollExtent - position.pixels < 24;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.current;
    // The task lists its calls newest first; a log reads top to bottom.
    final operations = widget.operations.reversed.toList(growable: false);
    if (operations.isEmpty) {
      return PaneEmpty(
        icon: Icons.terminal_rounded,
        title: s.t('workspace.noLogs'),
        body: s.t('workspace.noLogsHint'),
      );
    }
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.brightness == Brightness.dark
          ? AppColors.ink
          : const Color(0xFFFBFBFE),
      child: ListView.builder(
        key: const PageStorageKey<String>('workbench-output'),
        controller: _scroll,
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: operations.length,
        itemBuilder: (context, index) =>
            OutputRow(operation: operations[index]),
      ),
    );
  }
}

/// One tool call: what it was, how it went.
class OutputRow extends StatelessWidget {
  const OutputRow({super.key, required this.operation});

  final WorkspaceOperation operation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final operation = this.operation;
    final color = switch (operation.status) {
      'completed' => AppColors.teal,
      'inProgress' || 'pending' => AppColors.cyan,
      'failed' || 'error' => theme.colorScheme.error,
      _ => theme.colorScheme.outline,
    };
    final kind = operation.kind;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(operationIcon(kind), size: 15, color: color),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  operation.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    operationStatusLabel(operation.status),
                    if (kind != null && kind.isNotEmpty) kind,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: color.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The icon that tells what kind of tool call it was.
IconData operationIcon(String? kind) => switch (kind) {
  'edit' || 'write' || 'patch' => Icons.edit_note_rounded,
  'read' => Icons.description_outlined,
  'execute' || 'terminal' || 'command' => Icons.terminal_rounded,
  'search' || 'grep' => Icons.search_rounded,
  'fetch' || 'web' || 'browse' => Icons.language_rounded,
  'think' => Icons.psychology_outlined,
  _ => Icons.build_circle_outlined,
};

/// How a tool call went, as a word.
String operationStatusLabel(String status) {
  final s = AppStrings.current;
  return switch (status) {
    'completed' => s.t('acp.statusCompleted'),
    'inProgress' => s.t('acp.statusInProgress'),
    'pending' => s.t('acp.statusPending'),
    'failed' || 'error' => s.t('acp.statusFailed'),
    _ => s.t('acp.statusUnknown'),
  };
}
