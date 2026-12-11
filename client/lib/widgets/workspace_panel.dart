import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/subagent.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';
import 'diff_view.dart';
import 'split_diff_view.dart';
import 'subagent_detail.dart';

enum WorkspaceFileStatus { added, modified, deleted }

class WorkspaceFileChange {
  WorkspaceFileChange({required this.path, this.oldText, required this.newText})
    : additions = _countAdditions(oldText, newText),
      removals = _countRemovals(oldText, newText);

  final String path;
  final String? oldText;
  final String newText;
  final int additions;
  final int removals;

  WorkspaceFileStatus get status {
    final before = oldText ?? '';
    if (before.isEmpty && newText.isNotEmpty) return WorkspaceFileStatus.added;
    if (before.isNotEmpty && newText.isEmpty) {
      return WorkspaceFileStatus.deleted;
    }
    return WorkspaceFileStatus.modified;
  }

  static int _countAdditions(String? oldText, String newText) {
    if (newText.isEmpty) return 0;
    final before = _lines(oldText).toSet();
    return _lines(newText).where((line) => !before.contains(line)).length;
  }

  static int _countRemovals(String? oldText, String newText) {
    if ((oldText ?? '').isEmpty) return 0;
    final after = _lines(newText).toSet();
    return _lines(oldText).where((line) => !after.contains(line)).length;
  }

  static List<String> _lines(String? value) {
    if (value == null || value.isEmpty) return const [];
    final lines = value.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
    return lines;
  }
}

/// One tool/operation entry shown in the workspace pane.
class WorkspaceOperation {
  const WorkspaceOperation({
    required this.title,
    required this.status,
    this.kind,
  });

  final String title;
  final String status;
  final String? kind;
}

/// Right-hand pane for wide layouts: live file edits and tool operation logs.
///
/// The plan is intentionally not here; it floats at the top-right of the chat
/// so phones and wide layouts share the same affordance.
class WorkspacePanel extends StatefulWidget {
  const WorkspacePanel({
    super.key,
    required this.files,
    required this.operations,
    this.subagents = const [],
    this.focusedSubagentId,
    this.focusRevision = 0,
  });

  final List<WorkspaceFileChange> files;
  final List<WorkspaceOperation> operations;
  final List<SubagentInfo> subagents;

  /// Set by the chat rail on wide layouts; the matching card auto-expands.
  final String? focusedSubagentId;

  /// Counts focus requests, so asking for the same card again (after the
  /// pane was switched away) is still honoured.
  final int focusRevision;

  @override
  State<WorkspacePanel> createState() => _WorkspacePanelState();
}

enum _WorkspaceTab { changes, logs }

class _WorkspacePanelState extends State<WorkspacePanel> {
  _WorkspaceTab _tab = _WorkspaceTab.changes;

  @override
  void initState() {
    super.initState();
    if (widget.files.isEmpty && widget.subagents.isNotEmpty) {
      _tab = _WorkspaceTab.logs;
    }
  }

  @override
  void didUpdateWidget(covariant WorkspacePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final refocused = widget.focusRevision != oldWidget.focusRevision;
    if (widget.focusedSubagentId != null &&
        (refocused ||
            widget.focusedSubagentId != oldWidget.focusedSubagentId)) {
      _tab = _WorkspaceTab.logs;
    }
    if (oldWidget.subagents.isEmpty &&
        widget.subagents.isNotEmpty &&
        widget.files.isEmpty) {
      _tab = _WorkspaceTab.logs;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final dark = theme.brightness == Brightness.dark;
    final files = widget.files;
    final operations = widget.operations;

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: dark ? 0.56 : 0.66),
        border: Border(
          left: BorderSide(
            color: theme.colorScheme.outline.withValues(alpha: 0.55),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            AppColors.cyan.withValues(alpha: 0.22),
                            AppColors.violet.withValues(alpha: 0.18),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(
                        Icons.space_dashboard_outlined,
                        size: 18,
                        color: AppColors.cyan,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        s.t('workspace.title'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    if (files.isNotEmpty)
                      StatusPill(
                        label: files.length == 1
                            ? s.t('workspace.fileOne')
                            : s.t(
                                'workspace.files',
                                args: {'count': files.length},
                              ),
                        color: AppColors.teal,
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                _WorkspaceTabs(
                  selected: _tab,
                  changesCount: files.length,
                  logsCount: operations.length,
                  onChanged: (tab) => setState(() => _tab = tab),
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            color: theme.colorScheme.outline.withValues(alpha: 0.35),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: _tab == _WorkspaceTab.changes
                  ? _changesTab(context)
                  : _logsTab(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _changesTab(BuildContext context) {
    final s = AppStrings.current;
    final files = widget.files;
    if (files.isEmpty) {
      return _WorkspaceEmpty(
        key: const ValueKey('changes-empty'),
        icon: Icons.difference_outlined,
        title: s.t('workspace.noChanges'),
        body: s.t('workspace.noChangesHint'),
      );
    }
    final additions = files.fold<int>(0, (sum, file) => sum + file.additions);
    final removals = files.fold<int>(0, (sum, file) => sum + file.removals);
    final summary = Row(
      children: [
        Text(
          files.length == 1
              ? s.t('workspace.fileOne')
              : s.t('workspace.files', args: {'count': files.length}),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: 0.5),
            letterSpacing: 0.4,
          ),
        ),
        const Spacer(),
        Text(
          '+$additions',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: AppColors.teal, fontFamily: 'monospace'),
        ),
        const SizedBox(width: 8),
        Text(
          '-$removals',
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.error,
            fontFamily: 'monospace',
          ),
        ),
      ],
    );
    return ListView.builder(
      key: const PageStorageKey<String>('workspace-changes'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 26),
      itemCount: files.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: summary,
          );
        }
        final file = files[index - 1];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _ChangedFileTile(
            key: ValueKey(file.path),
            file: file,
            initiallyExpanded: files.length == 1,
          ),
        );
      },
    );
  }

  Widget _logsTab(BuildContext context) {
    final s = AppStrings.current;
    final operations = widget.operations;
    final subagents = widget.subagents;
    if (operations.isEmpty && subagents.isEmpty) {
      return _WorkspaceEmpty(
        key: const ValueKey('logs-empty'),
        icon: Icons.terminal_rounded,
        title: s.t('workspace.noLogs'),
        body: s.t('workspace.noLogsHint'),
      );
    }
    final hasSubagents = subagents.isNotEmpty;
    final hasOperations = operations.isNotEmpty;
    final count =
        (hasSubagents ? 1 + subagents.length : 0) +
        (hasSubagents && hasOperations ? 1 : 0) +
        (hasOperations ? 1 + operations.length : 0);
    return ListView.builder(
      key: const PageStorageKey<String>('workspace-logs'),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 26),
      itemCount: count,
      itemBuilder: (context, index) {
        var cursor = index;
        if (hasSubagents) {
          if (cursor == 0) {
            return _PanelSectionHeader(
              label: s.t('subagent.list'),
              count: subagents.length,
            );
          }
          cursor -= 1;
          if (cursor < subagents.length) {
            final subagent = subagents[cursor];
            final focused = widget.focusedSubagentId == subagent.id;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _SubagentCard(
                // A new focus request rebuilds the card expanded; anything
                // else keeps the state the user left it in.
                key: ValueKey(
                  'subagent-${subagent.id}-${focused ? widget.focusRevision : ''}',
                ),
                subagent: subagent,
                initiallyExpanded: focused,
              ),
            );
          }
          cursor -= subagents.length;
          if (hasOperations) {
            if (cursor == 0) return const SizedBox(height: 10);
            cursor -= 1;
          }
        }
        if (hasOperations) {
          if (cursor == 0) {
            return _PanelSectionHeader(
              label: s.t('workspace.logs'),
              count: operations.length,
            );
          }
          cursor -= 1;
          if (cursor >= 0 && cursor < operations.length) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _operationTile(context, operations[cursor]),
            );
          }
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _operationTile(BuildContext context, WorkspaceOperation operation) {
    final s = AppStrings.current;
    final theme = Theme.of(context);
    final color = switch (operation.status) {
      'completed' => AppColors.teal,
      'inProgress' || 'pending' => AppColors.cyan,
      'failed' || 'error' => theme.colorScheme.error,
      _ => theme.colorScheme.outline,
    };
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      radius: 14,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_operationIcon(operation.kind), size: 17, color: color),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  operation.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StatusPill(
                      label: _operationStatus(operation.status, s),
                      color: color,
                    ),
                    if (operation.kind != null && operation.kind!.isNotEmpty)
                      Text(
                        operation.kind!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.45,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static IconData _operationIcon(String? kind) => switch (kind) {
    'edit' || 'write' || 'patch' => Icons.edit_note_rounded,
    'read' => Icons.description_outlined,
    'execute' || 'terminal' || 'command' => Icons.terminal_rounded,
    'search' || 'grep' => Icons.search_rounded,
    'fetch' || 'web' || 'browse' => Icons.language_rounded,
    'think' => Icons.psychology_outlined,
    _ => Icons.build_circle_outlined,
  };

  static String _operationStatus(String status, AppStrings s) =>
      switch (status) {
        'completed' => s.t('acp.statusCompleted'),
        'inProgress' => s.t('acp.statusInProgress'),
        'pending' => s.t('acp.statusPending'),
        'failed' || 'error' => s.t('acp.statusFailed'),
        _ => s.t('acp.statusUnknown'),
      };
}

class _WorkspaceTabs extends StatelessWidget {
  const _WorkspaceTabs({
    required this.selected,
    required this.changesCount,
    required this.logsCount,
    required this.onChanged,
  });

  final _WorkspaceTab selected;
  final int changesCount;
  final int logsCount;
  final ValueChanged<_WorkspaceTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          _tab(
            context,
            _WorkspaceTab.changes,
            s.t('workspace.changes'),
            changesCount,
          ),
          _tab(context, _WorkspaceTab.logs, s.t('workspace.logs'), logsCount),
        ],
      ),
    );
  }

  Widget _tab(
    BuildContext context,
    _WorkspaceTab tab,
    String label,
    int count,
  ) {
    final theme = Theme.of(context);
    final active = selected == tab;
    return Expanded(
      child: Semantics(
        button: true,
        selected: active,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(tab),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(vertical: 11),
            constraints: const BoxConstraints(minHeight: 44),
            decoration: BoxDecoration(
              color: active
                  ? theme.colorScheme.surface.withValues(alpha: 0.95)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: active
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurface.withValues(alpha: 0.5),
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
                if (count > 0) ...[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? theme.colorScheme.primary.withValues(alpha: 0.12)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      '$count',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: active
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface.withValues(
                                alpha: 0.42,
                              ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChangedFileTile extends StatefulWidget {
  const _ChangedFileTile({
    super.key,
    required this.file,
    required this.initiallyExpanded,
  });

  final WorkspaceFileChange file;
  final bool initiallyExpanded;

  @override
  State<_ChangedFileTile> createState() => _ChangedFileTileState();
}

class _ChangedFileTileState extends State<_ChangedFileTile> {
  bool _split = false;

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    final theme = Theme.of(context);
    final status = file.status;
    final color = switch (status) {
      WorkspaceFileStatus.added => AppColors.teal,
      WorkspaceFileStatus.deleted => theme.colorScheme.error,
      WorkspaceFileStatus.modified => AppColors.amber,
    };
    return SurfaceCard(
      padding: EdgeInsets.zero,
      radius: 16,
      material: true,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: PageStorageKey<String>(file.path),
          initiallyExpanded: widget.initiallyExpanded,
          tilePadding: const EdgeInsets.fromLTRB(11, 2, 6, 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          leading: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.description_outlined, size: 16, color: color),
          ),
          title: Text(
            file.path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              fontSize: 12,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(
                  label: _statusLabel(status),
                  color: color,
                  icon: Icons.circle,
                ),
                Text(
                  '+${file.additions}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: AppColors.teal,
                    fontFamily: 'monospace',
                  ),
                ),
                Text(
                  '-${file.removals}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.error,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
            ),
          ),
          children: [
            Row(
              children: [
                const Spacer(),
                IconButton(
                  tooltip: AppStrings.current.t(
                    _split ? 'workspace.unified' : 'workspace.split',
                  ),
                  onPressed: () => setState(() => _split = !_split),
                  icon: Icon(
                    _split
                        ? Icons.view_agenda_outlined
                        : Icons.view_column_outlined,
                    size: 18,
                  ),
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            const SizedBox(height: 4),
            if (_split)
              SplitDiffView(oldText: file.oldText, newText: file.newText)
            else
              DiffView(
                path: file.path,
                oldText: file.oldText,
                newText: file.newText,
                showPath: false,
              ),
          ],
        ),
      ),
    );
  }

  static String _statusLabel(WorkspaceFileStatus status) => switch (status) {
    WorkspaceFileStatus.added => AppStrings.current.t('workspace.added'),
    WorkspaceFileStatus.deleted => AppStrings.current.t('workspace.deleted'),
    WorkspaceFileStatus.modified => AppStrings.current.t('workspace.modified'),
  };
}

class _SubagentCard extends StatelessWidget {
  const _SubagentCard({
    super.key,
    required this.subagent,
    required this.initiallyExpanded,
  });

  final SubagentInfo subagent;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = subagentColor(subagent.status);
    return SurfaceCard(
      padding: EdgeInsets.zero,
      radius: 14,
      material: true,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          tilePadding: const EdgeInsets.fromLTRB(11, 2, 6, 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          leading: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(subagentIcon(subagent.status), size: 17, color: color),
          ),
          title: Text(
            subagent.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(height: 1.3),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(
                  label: subagentStatusLabel(subagent.status),
                  color: color,
                ),
                if (subagent.agentType != null)
                  Text(
                    subagent.agentType!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
              ],
            ),
          ),
          children: [SubagentDetailView(subagent: subagent, showHeader: false)],
        ),
      ),
    );
  }
}

class _PanelSectionHeader extends StatelessWidget {
  const _PanelSectionHeader({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                letterSpacing: 1,
              ),
            ),
          ),
          Text(
            '$count',
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceEmpty extends StatelessWidget {
  const _WorkspaceEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
                border: Border.all(
                  color: theme.colorScheme.primary.withValues(alpha: 0.16),
                ),
              ),
              child: Icon(
                icon,
                size: 24,
                color: theme.colorScheme.primary.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 14),
            Text(title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
