import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../services/workspace_files.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../workspace_change.dart';
import '../workspace_files.dart';
import 'code_highlighter.dart';
import 'file_change_view.dart';

/// The icon a file is shown by, told by the end of its name.
IconData fileIconOf(String path) {
  final end = path.split('.').last.toLowerCase();
  return switch (end) {
    'md' || 'mdx' || 'txt' || 'rst' => Icons.article_outlined,
    'json' ||
    'yaml' ||
    'yml' ||
    'toml' ||
    'xml' ||
    'plist' => Icons.data_object,
    'png' ||
    'jpg' ||
    'jpeg' ||
    'gif' ||
    'webp' ||
    'svg' ||
    'ico' => Icons.image_outlined,
    'dart' ||
    'js' ||
    'mjs' ||
    'ts' ||
    'tsx' ||
    'jsx' ||
    'py' ||
    'go' ||
    'rs' ||
    'java' ||
    'kt' ||
    'swift' ||
    'c' ||
    'cc' ||
    'cpp' ||
    'h' ||
    'hpp' ||
    'cs' ||
    'rb' ||
    'php' => Icons.code,
    'sh' || 'bash' || 'zsh' => Icons.terminal_rounded,
    'lock' || 'sum' || 'mod' => Icons.lock_clock_outlined,
    _ => Icons.description_outlined,
  };
}

/// The last part of a path: what a file is called.
String fileNameOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? path : path.substring(slash + 1);
}

/// The part before it: where the file is.
String fileFolderOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

/// How large a file is, in bytes a person reads.
String fileSizeText(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kilo = bytes / 1024;
  if (kilo < 1024) return '${kilo.toStringAsFixed(kilo < 10 ? 1 : 0)} KB';
  final mega = kilo / 1024;
  if (mega < 1024) return '${mega.toStringAsFixed(mega < 10 ? 1 : 0)} MB';
  return '${(mega / 1024).toStringAsFixed(1)} GB';
}

/// A file of a task's workspace as it is on disk: read-only, numbered by
/// line.
///
/// The text is read once and kept by the store; a way to read it again is in
/// the strip above. When the task changed the file, its change is one step
/// away.
class FileView extends StatefulWidget {
  const FileView({
    super.key,
    required this.folder,
    required this.path,
    required this.files,
    this.change,
    this.onOpenChange,
    this.onClose,
  });

  /// The workspace the file is in; null when the task's is not known.
  final WorkspaceFolder? folder;
  final String path;
  final WorkspaceFilesStore files;

  /// How the task changed the file, when it did.
  final WorkspaceFileChange? change;
  final VoidCallback? onOpenChange;

  /// Shown once closed when the view covers what is under it.
  final VoidCallback? onClose;

  @override
  State<FileView> createState() => _FileViewState();
}

class _FileViewState extends State<FileView> {
  /// What the lines were made of, so they are made once per text and per
  /// theme around them.
  String? _source;
  bool? _dark;
  List<List<TextSpan>> _lines = const [];
  bool _readQueued = false;
  bool _readAgainQueued = false;

  WorkspaceFolder? get _folder => widget.folder;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(FileView old) {
    super.didUpdateWidget(old);
    if (old.folder != widget.folder || old.path != widget.path) {
      _ask();
    } else if (old.change?.oldText != widget.change?.oldText ||
        old.change?.newText != widget.change?.newText) {
      _ask(again: true);
    }
  }

  void _ask({bool again = false}) {
    if (_readQueued) {
      _readAgainQueued = _readAgainQueued || again;
      return;
    }
    _readQueued = true;
    _readAgainQueued = again;
    // After this build: the store tells its listeners at once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readQueued = false;
      final again = _readAgainQueued;
      _readAgainQueued = false;
      if (!mounted) return;
      final folder = _folder;
      if (folder == null) return;
      unawaited(widget.files.read(folder, widget.path, again: again));
    });
  }

  List<List<TextSpan>> _linesOf(BuildContext context, WorkspaceFileText text) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (!identical(_source, text.content) || _dark != dark || _lines.isEmpty) {
      _source = text.content;
      _dark = dark;
      _lines = highlightLines(
        text.content,
        codeLanguageOf(widget.path),
        codeThemeOf(context),
      );
    }
    return _lines;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.files,
      builder: (context, _) {
        final folder = _folder;
        final text = folder == null
            ? null
            : widget.files.textOf(folder, widget.path);
        if (text != null) {
          _linesOf(context, text);
        } else if (folder != null &&
            !widget.files.readingText(folder, widget.path) &&
            widget.files.problemOfText(folder, widget.path) == null) {
          _ask();
        }
        // Its own ground, wherever it is shown: over a conversation too.
        return ColoredBox(
          color: editorColor(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _strip(context, text),
              _notice(context, folder, text),
              Expanded(child: _body(context, folder, text)),
            ],
          ),
        );
      },
    );
  }

  /// The file's name and where it is, how large it is, and what can be done
  /// about it.
  Widget _strip(BuildContext context, WorkspaceFileText? text) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final path = widget.path;
    final change = widget.change;
    final mono = theme.textTheme.titleSmall?.copyWith(
      fontFamily: 'monospace',
      fontSize: 13,
    );
    final name = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(fileIconOf(path), size: 17, color: AppColors.cyan),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            fileNameOf(path),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mono?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
    final where = Text(
      fileFolderOf(path).isEmpty ? '.' : fileFolderOf(path),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.labelSmall?.copyWith(
        fontFamily: 'monospace',
        color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
      ),
    );
    final facts = <Widget>[
      Text(
        s.t('workbench.fileLines', args: {'count': _lines.length}),
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
        ),
      ),
      const SizedBox(width: 8),
      Text(
        fileSizeText(text?.size ?? 0),
        style: theme.textTheme.labelSmall?.copyWith(
          fontFamily: 'monospace',
          color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
        ),
      ),
    ];
    final folder = _folder;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (change != null)
          Tooltip(
            message: s.t('workbench.openDiff'),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: widget.onOpenChange,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusPill(
                      label: fileChangeLabel(change.status),
                      color: fileChangeColor(context, change.status),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '+${change.additions}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: AppColors.teal,
                        fontFamily: 'monospace',
                      ),
                    ),
                    Text(
                      ' -${change.removals}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.error,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        IconButton(
          tooltip: s.t('workbench.filesRefresh'),
          onPressed: folder == null
              ? null
              : () => unawaited(widget.files.read(folder, path, again: true)),
          icon: const Icon(Icons.refresh_rounded, size: 19),
          constraints: const BoxConstraints.tightFor(width: 34, height: 34),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
        ),
        if (widget.onClose case final close?)
          IconButton(
            tooltip: s.t('common.close'),
            onPressed: close,
            icon: const Icon(Icons.close_rounded, size: 22),
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
      ],
    );
    return Container(
      padding: EdgeInsets.fromLTRB(isTouchLayout(context) ? 12 : 16, 6, 4, 6),
      decoration: BoxDecoration(
        color: panelColor(context),
        border: Border(bottom: BorderSide(color: hairlineColor(context))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Narrow, the file is named by itself: what it is called comes
          // first, and where it is sits under that.
          if (constraints.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: name),
                    if (text != null) ...facts,
                    actions,
                  ],
                ),
                Row(
                  children: [
                    const SizedBox(width: 25),
                    Expanded(child: where),
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(child: name),
                    const SizedBox(width: 12),
                    Flexible(child: where),
                  ],
                ),
              ),
              if (text != null) ...facts,
              const SizedBox(width: 4),
              actions,
            ],
          );
        },
      ),
    );
  }

  /// What keeps the file from being whole, when something does.
  Widget _notice(
    BuildContext context,
    WorkspaceFolder? folder,
    WorkspaceFileText? text,
  ) {
    final s = AppStrings.current;
    final theme = Theme.of(context);
    final String? saying = switch ((folder, text)) {
      (null, _) => s.t('workbench.filesNoWorkspace'),
      (_, WorkspaceFileText(binary: true)) => s.t('workbench.fileBinary'),
      (_, WorkspaceFileText(truncated: true)) => s.t('workbench.fileCut'),
      _ => null,
    };
    if (saying == null) return const SizedBox.shrink();
    final color = theme.colorScheme.tertiary;
    return Container(
      key: const ValueKey('file-notice'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      color: color.withValues(alpha: 0.12),
      child: Text(
        saying,
        style: theme.textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    WorkspaceFolder? folder,
    WorkspaceFileText? text,
  ) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    if (folder != null && text == null) {
      final problem = widget.files.problemOfText(folder, widget.path);
      if (problem == null) {
        // Not read yet, or let go of since: asked for after this build.
        _ask();
        return const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        );
      }
      return _Message(
        text: workspaceFilesProblemText(problem, agent: folder.app.name),
        action: s.t('common.retry'),
        onAction: () =>
            unawaited(widget.files.read(folder, widget.path, again: true)),
      );
    }
    if (text == null || text.binary || text.content.isEmpty) {
      return _Message(text: s.t('workbench.fileEmpty'));
    }
    final lines = _lines;
    final mono = theme.textTheme.bodySmall?.copyWith(
      fontFamily: 'monospace',
      fontSize: 12,
      height: 1.6,
    );
    final number = mono?.copyWith(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.32),
    );
    // Room for the largest number, so the text starts at one place.
    final gutter = 14.0 * '${lines.length}'.length + 12;
    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: lines.length,
        itemBuilder: (context, index) => _CodeLine(
          number: index + 1,
          spans: lines[index],
          gutter: gutter,
          style: mono,
          numberStyle: number,
        ),
      ),
    );
  }
}

/// One line of a file: its number, then the line.
class _CodeLine extends StatelessWidget {
  const _CodeLine({
    required this.number,
    required this.spans,
    required this.gutter,
    required this.style,
    required this.numberStyle,
  });

  final int number;
  final List<TextSpan> spans;
  final double gutter;
  final TextStyle? style;
  final TextStyle? numberStyle;

  @override
  Widget build(BuildContext context) {
    final empty =
        spans.isEmpty || (spans.length == 1 && spans.single.text == '');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: gutter,
          child: Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              '$number',
              textAlign: TextAlign.right,
              style: numberStyle,
            ),
          ),
        ),
        Expanded(
          child: Text.rich(
            // An empty line still takes a line.
            TextSpan(text: empty ? ' ' : null, children: empty ? null : spans),
            style: style,
          ),
        ),
        const SizedBox(width: 16),
      ],
    );
  }
}

/// Says something in the place of what cannot be shown, with a way on.
class _Message extends StatelessWidget {
  const _Message({required this.text, this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            if (action != null && onAction != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(onPressed: onAction, child: Text(action!)),
            ],
          ],
        ),
      ),
    );
  }
}
