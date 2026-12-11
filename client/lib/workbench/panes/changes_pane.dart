import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../ui/app_theme.dart';
import 'pane_empty.dart';
import '../workspace_change.dart';
import '../views/file_change_view.dart';

/// Every file the agent has changed in the task.
class ChangesPane extends StatelessWidget {
  const ChangesPane({super.key, required this.files, this.onOpenFile});

  final List<WorkspaceFileChange> files;

  /// Asks to show one file's diff with more room.
  final ValueChanged<WorkspaceFileChange>? onOpenFile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final files = this.files;
    if (files.isEmpty) {
      return PaneEmpty(
        icon: Icons.difference_outlined,
        title: s.t('workspace.noChanges'),
        body: s.t('workspace.noChangesHint'),
      );
    }
    var additions = 0;
    var removals = 0;
    for (final file in files) {
      additions += file.additions;
      removals += file.removals;
    }
    final mono = theme.textTheme.labelSmall?.copyWith(fontFamily: 'monospace');
    return ListView.builder(
      key: const PageStorageKey<String>('workbench-changes'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      itemCount: files.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    files.length == 1
                        ? s.t('workspace.fileOne')
                        : s.t('workspace.files', args: {'count': files.length}),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                Text(
                  '+$additions',
                  style: mono?.copyWith(color: AppColors.teal),
                ),
                const SizedBox(width: 8),
                Text(
                  '-$removals',
                  style: mono?.copyWith(color: theme.colorScheme.error),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: FileChangeTile(
            key: ValueKey(files[index - 1].path),
            file: files[index - 1],
            initiallyExpanded: files.length == 1,
            onOpen: onOpenFile,
          ),
        );
      },
    );
  }
}
