import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/workspace_selection.dart';
import '../services/agent_workspaces.dart';
import '../ui/app_theme.dart';
import '../ui/haptics.dart';

export '../models/workspace_selection.dart';

/// Two-step picker: workspace first, then either a fresh task or one of the
/// workspace's persisted tasks (opened with `step --resume`).
Future<WorkspaceSelection?> showWorkspacePicker(
  BuildContext context, {
  required AgentWorkspaceIndex index,
  String? activeCwd,
}) {
  return showModalBottomSheet<WorkspaceSelection>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => SafeArea(
      top: false,
      child: _WorkspacePickerSheet(index: index, activeCwd: activeCwd),
    ),
  );
}

class _WorkspacePickerSheet extends StatefulWidget {
  const _WorkspacePickerSheet({required this.index, this.activeCwd});

  final AgentWorkspaceIndex index;
  final String? activeCwd;

  @override
  State<_WorkspacePickerSheet> createState() => _WorkspacePickerSheetState();
}

class _WorkspacePickerSheetState extends State<_WorkspacePickerSheet> {
  AgentWorkspaceInfo? _workspace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final workspace = _workspace;
    final height = MediaQuery.sizeOf(context).height * 0.68;
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 10),
            child: Row(
              children: [
                if (workspace != null)
                  IconButton(
                    tooltip: AppStrings.current.t('workspace.chooseWorkspace'),
                    onPressed: () => setState(() => _workspace = null),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        workspace?.name ??
                            AppStrings.current.t('workspace.chooseWorkspace'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        workspace != null
                            ? workspace.cwd
                            : AppStrings.current.t(
                                'workspace.chooseWorkspaceHint',
                              ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.55,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: workspace == null
                ? _workspaceList(context)
                : _taskList(context, workspace),
          ),
        ],
      ),
    );
  }

  Widget _workspaceList(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.index.workspaces.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            AppStrings.current.t('workspace.noSessions'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      itemCount: widget.index.workspaces.length,
      itemBuilder: (context, index) {
        final workspace = widget.index.workspaces[index];
        final active = widget.activeCwd == workspace.cwd;
        final meta = AppStrings.current.t(
          'workspace.workspaceMeta',
          args: {'count': workspace.sessionCount},
        );
        return ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          leading: _Glyph(
            icon: Icons.folder_open_rounded,
            color: active ? AppColors.violet : const Color(0xFF0284C7),
          ),
          title: Row(
            children: [
              Flexible(
                child: Text(
                  workspace.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (active) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.check_circle_rounded,
                  size: 15,
                  color: theme.colorScheme.primary,
                ),
              ],
            ],
          ),
          subtitle: Text(
            '$meta · ${_directory(workspace.cwd)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded, size: 20),
          onTap: () {
            unawaited(Haptics.tap());
            setState(() => _workspace = workspace);
          },
        );
      },
    );
  }

  Widget _taskList(BuildContext context, AgentWorkspaceInfo workspace) {
    final theme = Theme.of(context);
    final sessions = workspace.sessions;
    final taskStart = sessions.isNotEmpty ? 2 : 1;
    final count =
        1 +
        (sessions.isNotEmpty ? 1 : 0) +
        sessions.length +
        (sessions.isEmpty ? 1 : 0);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      itemCount: count,
      itemBuilder: (context, index) {
        if (index == 0) {
          return ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: _Glyph(icon: Icons.add_rounded, color: AppColors.violet),
            title: Text(AppStrings.current.t('workspace.newSession')),
            subtitle: Text(
              workspace.cwd,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 20),
            onTap: () => _select(
              WorkspaceSelection(
                cwd: workspace.cwd,
                workspaceName: workspace.name,
              ),
            ),
          );
        }
        if (sessions.isNotEmpty && index == 1) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Text(
              AppStrings.current.t('workspace.recentTasks'),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
                letterSpacing: 0.4,
              ),
            ),
          );
        }
        if (sessions.isEmpty) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
            child: Text(
              AppStrings.current.t('workspace.noSessions'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              ),
            ),
          );
        }
        final task = sessions[index - taskStart];
        return Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            leading: const _Glyph(
              icon: Icons.history_rounded,
              color: Color(0xFFD97706),
            ),
            title: Text(
              task.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: task.preview == null
                ? null
                : Text(
                    task.preview!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
            trailing: task.updatedAt == null
                ? null
                : Text(
                    _time(task.updatedAt!),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(
                        alpha: 0.38,
                      ),
                    ),
                  ),
            onTap: () => _select(
              WorkspaceSelection(
                cwd: workspace.cwd,
                workspaceName: workspace.name,
                sessionId: task.id,
                taskTitle: task.title,
              ),
            ),
          ),
        );
      },
    );
  }

  void _select(WorkspaceSelection selection) {
    unawaited(Haptics.success());
    Navigator.of(context).pop(selection);
  }

  static String _directory(String cwd) {
    final parts = cwd.split('/').where((part) => part.isNotEmpty).toList();
    if (parts.length <= 2) return cwd;
    return '…/${parts.sublist(parts.length - 2).join('/')}';
  }

  static String _time(DateTime value) {
    final now = DateTime.now();
    final diff = now.difference(value);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) {
      final hour = value.hour.toString().padLeft(2, '0');
      final minute = value.minute.toString().padLeft(2, '0');
      return '$hour:$minute';
    }
    final month = value.month.toString().padLeft(2, '0');
    final day = value.day.toString().padLeft(2, '0');
    return '$month-$day';
  }
}

class _Glyph extends StatelessWidget {
  const _Glyph({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Icon(icon, size: 19, color: color),
    );
  }
}
