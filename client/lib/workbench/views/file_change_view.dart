import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../../ui/design_tokens.dart';
import '../../widgets/diff_view.dart';
import '../../widgets/split_diff_view.dart';
import '../workspace_change.dart';

/// The colour a change to a file is drawn in.
Color fileChangeColor(BuildContext context, WorkspaceFileStatus status) =>
    switch (status) {
      WorkspaceFileStatus.added => AppColors.teal,
      WorkspaceFileStatus.deleted => Theme.of(context).colorScheme.error,
      WorkspaceFileStatus.modified => AppColors.amber,
    };

/// What kind of change a file has, as a word.
String fileChangeLabel(WorkspaceFileStatus status) => switch (status) {
  WorkspaceFileStatus.added => AppStrings.current.t('workspace.added'),
  WorkspaceFileStatus.deleted => AppStrings.current.t('workspace.deleted'),
  WorkspaceFileStatus.modified => AppStrings.current.t('workspace.modified'),
};

/// The icon that tells a change apart.
IconData fileChangeIcon(WorkspaceFileStatus status) => switch (status) {
  WorkspaceFileStatus.added => Icons.add_circle_outline_rounded,
  WorkspaceFileStatus.deleted => Icons.remove_circle_outline_rounded,
  WorkspaceFileStatus.modified => Icons.edit_outlined,
};

/// One changed file in a list: its status, the lines added and removed, and
/// its diff once opened.
class FileChangeTile extends StatefulWidget {
  const FileChangeTile({
    super.key,
    required this.file,
    this.initiallyExpanded = false,
    this.onOpen,
  });

  final WorkspaceFileChange file;
  final bool initiallyExpanded;

  /// Asks to show the diff with more room: a page, or a tab of its own.
  final ValueChanged<WorkspaceFileChange>? onOpen;

  @override
  State<FileChangeTile> createState() => _FileChangeTileState();
}

class _FileChangeTileState extends State<FileChangeTile> {
  bool _split = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final file = widget.file;
    final status = file.status;
    final color = fileChangeColor(context, status);
    final open = widget.onOpen;
    return SurfaceCard(
      padding: EdgeInsets.zero,
      radius: 14,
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
              borderRadius: BorderRadius.circular(AppRadii.icon),
            ),
            child: Icon(fileChangeIcon(status), size: 16, color: color),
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
                  label: fileChangeLabel(status),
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
                if (open != null)
                  IconButton(
                    tooltip: AppStrings.current.t('workbench.openDiff'),
                    onPressed: () => open(file),
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    constraints: const BoxConstraints.tightFor(
                      width: 44,
                      height: 40,
                    ),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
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
            _diff(),
          ],
        ),
      ),
    );
  }

  Widget _diff() => _split
      ? SplitDiffView(
          oldText: widget.file.oldText,
          newText: widget.file.newText,
        )
      : DiffView(
          path: widget.file.path,
          oldText: widget.file.oldText,
          newText: widget.file.newText,
          showPath: false,
        );
}

/// A file's whole change with its heading, filling whatever it is given: a
/// phone's screen, or a tab of the workbench.
class FileDiffView extends StatefulWidget {
  const FileDiffView({super.key, required this.file, this.onClose});

  final WorkspaceFileChange file;

  /// Shown once closed when the view covers what is under it.
  final VoidCallback? onClose;

  @override
  State<FileDiffView> createState() => _FileDiffViewState();
}

class _FileDiffViewState extends State<FileDiffView> {
  bool _split = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final file = widget.file;
    final color = fileChangeColor(context, file.status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slash = file.path.lastIndexOf('/');
              final name = slash < 0
                  ? file.path
                  : file.path.substring(slash + 1);
              final folder = slash < 0 ? '' : file.path.substring(0, slash);
              final mono = theme.textTheme.titleSmall?.copyWith(
                fontFamily: 'monospace',
                fontSize: 13,
              );
              final title = Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: mono?.copyWith(fontWeight: FontWeight.w600),
              );
              final mark = Icon(
                fileChangeIcon(file.status),
                size: 18,
                color: color,
              );
              final status = StatusPill(
                label: fileChangeLabel(file.status),
                color: color,
              );
              final added = Text(
                '+${file.additions}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: AppColors.teal,
                  fontFamily: 'monospace',
                ),
              );
              final removed = Text(
                '-${file.removals}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.error,
                  fontFamily: 'monospace',
                ),
              );
              final toggle = IconButton(
                tooltip: AppStrings.current.t(
                  _split ? 'workspace.unified' : 'workspace.split',
                ),
                onPressed: () => setState(() => _split = !_split),
                icon: Icon(
                  _split
                      ? Icons.view_agenda_outlined
                      : Icons.view_column_outlined,
                  size: 20,
                ),
              );
              final close = widget.onClose;
              // Narrow, the file is named by itself: what it is called
              // comes first, and where it is sits under that.
              if (constraints.maxWidth < 520) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        mark,
                        const SizedBox(width: 8),
                        Expanded(child: title),
                        toggle,
                        if (close != null)
                          IconButton(
                            tooltip: AppStrings.current.t('common.close'),
                            onPressed: close,
                            icon: const Icon(Icons.close_rounded, size: 22),
                          ),
                      ],
                    ),
                    Row(
                      children: [
                        const SizedBox(width: 26),
                        Expanded(
                          child: Text(
                            folder,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontFamily: 'monospace',
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
                            ),
                          ),
                        ),
                        status,
                        const SizedBox(width: 10),
                        added,
                        const SizedBox(width: 6),
                        removed,
                      ],
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  mark,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      file.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono,
                    ),
                  ),
                  status,
                  const SizedBox(width: 10),
                  added,
                  const SizedBox(width: 6),
                  removed,
                  const SizedBox(width: 2),
                  toggle,
                  if (close != null)
                    IconButton(
                      tooltip: AppStrings.current.t('common.close'),
                      onPressed: close,
                      icon: const Icon(Icons.close_rounded, size: 22),
                    ),
                ],
              );
            },
          ),
        ),
        Divider(
          height: 1,
          color: theme.colorScheme.outline.withValues(alpha: 0.5),
        ),
        Expanded(child: _diff()),
      ],
    );
  }

  Widget _diff() => _split
      ? SplitDiffView(
          oldText: widget.file.oldText,
          newText: widget.file.newText,
          maxLines: 100000,
        )
      : DiffView(
          path: widget.file.path,
          oldText: widget.file.oldText,
          newText: widget.file.newText,
          // The heading above already names the file.
          showPath: false,
        );
}
