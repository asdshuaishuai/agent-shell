import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../services/workspace_files.dart';
import '../../ui/app_widgets.dart';
import '../chrome/commands.dart' show altKeyName;
import '../views/file_change_view.dart';
import '../views/file_view.dart';
import '../workspace_change.dart';
import '../workspace_files.dart';

/// One line of the tree: a folder or a file, or what became of reading a
/// folder that stands open, and how deep it stands.
typedef _Row = ({
  WorkspaceFileEntry? entry,
  WorkspaceFilesProblem? problem,
  String path,
  int depth,
  bool expanded,
  bool empty,
});

/// The files of a workspace as a tree.
///
/// A folder opens where it stands, and its contents are read when it first
/// does. A file is shown where it is asked for: in front, or with the option
/// key (the alt key elsewhere) beside what is in front. What the task at hand
/// changed is marked, and the mark opens the change.
class FilesPane extends StatefulWidget {
  const FilesPane({
    super.key,
    required this.files,
    required this.folder,
    required this.onOpenFile,
    this.changed = const {},
    this.onOpenChange,
    this.activePath,
    this.canBeside = false,
  });

  final WorkspaceFilesStore files;

  /// The workspace whose files are shown; null while there is none at hand.
  final WorkspaceFolder? folder;

  /// Asks to show the file at [path]; beside what is in front with [beside].
  final void Function(String path, {bool beside}) onOpenFile;

  /// How the task at hand changed a file, by path.
  final Map<String, WorkspaceFileChange> changed;
  final ValueChanged<String>? onOpenChange;

  /// The file whose tab the user is at.
  final String? activePath;

  /// Whether a file can be asked for beside what is in front.
  final bool canBeside;

  @override
  State<FilesPane> createState() => _FilesPaneState();
}

class _FilesPaneState extends State<FilesPane> {
  /// The folders that stand open, by path; the workspace's own always does
  /// until the user closes it.
  Set<String> _open = {''};

  @override
  void initState() {
    super.initState();
    _readAfter(_open.toList());
  }

  @override
  void didUpdateWidget(FilesPane old) {
    super.didUpdateWidget(old);
    // Another workspace is another tree.
    if (old.folder == widget.folder) return;
    _open = {''};
    _readAfter(_open.toList());
  }

  /// Reads the folders that stand open and were not read, once this build is
  /// over: the store tells its listeners at once.
  void _readAfter(List<String> paths) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final folder = widget.folder;
      if (folder == null) return;
      for (final path in paths) {
        unawaited(widget.files.open(folder, path));
      }
    });
  }

  void _toggle(String path) {
    setState(() {
      if (!_open.remove(path)) _open.add(path);
    });
    if (_open.contains(path)) {
      final folder = widget.folder;
      if (folder != null) unawaited(widget.files.open(folder, path));
    }
  }

  /// The folders that stand open, are not read and were not refused: they
  /// are asked for after the build that found them.
  List<String> _missing = const [];

  /// What stands in the tree just now, from the workspace's own folder down
  /// through the ones that are open.
  List<_Row> _rows(WorkspaceFolder folder) {
    final rows = <_Row>[];
    final missing = <String>[];

    /// What is under an open folder: its entries, or what became of reading
    /// it.
    void under(String path, int depth) {
      final entries = widget.files.entriesOf(folder, path);
      if (entries == null) {
        final problem = widget.files.problemOf(folder, path);
        if (problem == null) missing.add(path);
        rows.add((
          entry: null,
          problem: problem,
          path: path,
          depth: depth,
          expanded: false,
          empty: false,
        ));
        return;
      }
      if (entries.isEmpty) {
        rows.add((
          entry: null,
          problem: null,
          path: path,
          depth: depth,
          expanded: false,
          empty: true,
        ));
      }
      for (final entry in entries) {
        final full = path.isEmpty ? entry.name : '$path/${entry.name}';
        final expanded = entry.isDir && _open.contains(full);
        rows.add((
          entry: entry,
          problem: null,
          path: full,
          depth: depth,
          expanded: expanded,
          empty: false,
        ));
        if (expanded) under(full, depth + 1);
      }
    }

    under('', 0);
    _missing = missing;
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.current;
    return ListenableBuilder(
      listenable: widget.files,
      builder: (context, _) {
        final folder = widget.folder;
        if (folder == null) {
          return _Say(text: s.t('workbench.filesNoWorkspace'));
        }
        final rows = _rows(folder);
        if (_missing.isNotEmpty) _readAfter(_missing);
        return ColoredBox(
          color: editorColor(context),
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final row = rows[index];
              final entry = row.entry;
              if (entry == null) {
                final indent = 6.0 + (row.depth + 1) * 14;
                if (row.problem case final problem?) {
                  return _Say(
                    key: ValueKey('files-problem-${row.path}'),
                    indent: indent,
                    text: workspaceFilesProblemText(
                      problem,
                      agent: folder.app.name,
                    ),
                    action: s.t('common.retry'),
                    onAction: () =>
                        unawaited(widget.files.open(folder, row.path)),
                  );
                }
                if (row.empty) {
                  return _Say(
                    key: ValueKey('files-empty-${row.path}'),
                    indent: indent,
                    text: s.t('workbench.filesEmpty'),
                  );
                }
                return Padding(
                  key: ValueKey('files-reading-${row.path}'),
                  padding: EdgeInsets.only(left: indent + 2, top: 8, bottom: 8),
                  child: const Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.6),
                    ),
                  ),
                );
              }
              final change = widget.changed[row.path];
              return _EntryRow(
                key: ValueKey('file-${row.path}'),
                name: entry.name,
                path: row.path,
                depth: row.depth,
                kind: entry.kind,
                size: entry.size,
                expanded: row.expanded,
                active: widget.activePath == row.path,
                change: entry.isDir ? null : change,
                canBeside: widget.canBeside,
                onToggle: () => _toggle(row.path),
                onOpen: ({bool beside = false}) =>
                    widget.onOpenFile(row.path, beside: beside),
                onOpenChange: widget.onOpenChange == null
                    ? null
                    : () => widget.onOpenChange!(row.path),
              );
            },
          ),
        );
      },
    );
  }
}

/// One folder or file of the tree.
class _EntryRow extends StatefulWidget {
  const _EntryRow({
    super.key,
    required this.name,
    required this.path,
    required this.depth,
    required this.kind,
    required this.size,
    required this.expanded,
    required this.active,
    required this.change,
    required this.canBeside,
    required this.onToggle,
    required this.onOpen,
    required this.onOpenChange,
  });

  final String name;
  final String path;
  final int depth;
  final WorkspaceFileKind kind;
  final int size;
  final bool expanded;
  final bool active;
  final WorkspaceFileChange? change;
  final bool canBeside;
  final VoidCallback onToggle;
  final void Function({bool beside}) onOpen;
  final VoidCallback? onOpenChange;

  @override
  State<_EntryRow> createState() => _EntryRowState();
}

class _EntryRowState extends State<_EntryRow> {
  /// The click that asked for the file to go beside the one in front. It is
  /// not also a click on the file, which would bring it in front.
  bool _taken = false;

  void _letGo() {
    // After the click it held back was sorted out, whichever way it went.
    scheduleMicrotask(() => _taken = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final touch = isTouchLayout(context);
    final s = AppStrings.current;
    final dir = widget.kind == WorkspaceFileKind.dir;
    final change = widget.change;
    final foreground = widget.active
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurface.withValues(alpha: dir ? 0.9 : 0.78);
    final icon = dir
        ? (widget.expanded ? Icons.folder_open_outlined : Icons.folder_outlined)
        : fileIconOf(widget.path);
    final row = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: () {
          if (_taken) return;
          if (dir) {
            widget.onToggle();
          } else {
            widget.onOpen();
          }
        },
        child: Container(
          constraints: BoxConstraints(minHeight: touch ? 40 : 26),
          padding: EdgeInsets.only(
            left: 6 + widget.depth * 14.0,
            right: 8,
            top: touch ? 8 : 3,
            bottom: touch ? 8 : 3,
          ),
          decoration: BoxDecoration(
            color: widget.active
                ? theme.colorScheme.primary.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 18,
                child: dir
                    ? Icon(
                        widget.expanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_right_rounded,
                        size: 16,
                        color: theme.colorScheme.onSurface.withValues(
                          alpha: 0.55,
                        ),
                      )
                    : null,
              ),
              Icon(icon, size: 16, color: widget.active ? foreground : null),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    height: 1.3,
                    color: foreground,
                    fontWeight: widget.active ? FontWeight.w600 : null,
                  ),
                ),
              ),
              if (change == null && !dir)
                Text(
                  fileSizeText(widget.size),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: 'monospace',
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.34),
                  ),
                ),
              if (change != null)
                Tooltip(
                  message:
                      '${fileChangeLabel(change.status)}  +${change.additions} -${change.removals}',
                  waitDuration: const Duration(milliseconds: 500),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(5),
                    onTap: widget.onOpenChange,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      child: Text(
                        switch (change.status) {
                          WorkspaceFileStatus.added => 'A',
                          WorkspaceFileStatus.deleted => 'D',
                          WorkspaceFileStatus.modified => 'M',
                        },
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                          color: fileChangeColor(context, change.status),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final beside = widget.canBeside && !dir;
    return Tooltip(
      message: beside
          ? '${widget.path}\n${s.t('workbench.splitHint', args: {'modifier': altKeyName})}'
          : widget.path,
      waitDuration: const Duration(milliseconds: 600),
      child: !beside
          ? row
          : Listener(
              // The option key on a click shows the file beside what is in
              // front, as it does a tab.
              onPointerDown: (event) {
                if (event.kind != PointerDeviceKind.mouse) return;
                if (event.buttons == kPrimaryMouseButton &&
                    HardwareKeyboard.instance.isAltPressed) {
                  _taken = true;
                  widget.onOpen(beside: true);
                }
              },
              onPointerUp: (_) => _letGo(),
              onPointerCancel: (_) => _letGo(),
              child: row,
            ),
    );
  }
}

/// Says something where a list would be.
class _Say extends StatelessWidget {
  const _Say({
    super.key,
    required this.text,
    this.indent = 14,
    this.action,
    this.onAction,
  });

  final String text;

  /// How far in from the edge, as deep as what it stands for.
  final double indent;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(indent, 8, 14, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            text,
            style: theme.textTheme.labelSmall?.copyWith(
              height: 1.4,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          if (action != null && onAction != null) ...[
            const SizedBox(height: 6),
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              child: Text(action!),
            ),
          ],
        ],
      ),
    );
  }
}
