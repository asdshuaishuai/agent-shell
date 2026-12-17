import 'package:flutter/material.dart';

import '../ui/design_tokens.dart';

class FileTreeView extends StatelessWidget {
  const FileTreeView({super.key, this.root, required this.paths});

  final String? root;
  final List<String> paths;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tree = _TreeNode(name: root ?? '', isFile: false);
    for (final path in paths) {
      final parts = path.split('/').where((part) => part.isNotEmpty).toList();
      var node = tree;
      for (var i = 0; i < parts.length; i++) {
        final part = parts[i];
        final isFile = i == parts.length - 1;
        node = node.children.putIfAbsent(
          part,
          () => _TreeNode(name: part, isFile: isFile),
        );
      }
    }

    final rows = <Widget>[];
    if (root != null && root!.isNotEmpty) {
      rows.add(
        Row(
          children: [
            Icon(
              Icons.folder_open_rounded,
              size: 15,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                root!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontFamily: 'monospace',
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
      );
    }
    void visit(_TreeNode node, int depth) {
      final children = node.children.values.toList()
        ..sort((a, b) {
          if (a.isFile == b.isFile) return a.name.compareTo(b.name);
          return a.isFile ? 1 : -1;
        });
      for (final child in children) {
        rows.add(
          Padding(
            padding: EdgeInsets.only(
              left: (root == null ? depth : depth + 1) * 14.0,
              top: 4,
            ),
            child: Row(
              children: [
                Icon(
                  child.isFile
                      ? Icons.insert_drive_file_outlined
                      : Icons.folder_outlined,
                  size: 14,
                  color: child.isFile
                      ? theme.colorScheme.onSurface.withValues(alpha: 0.45)
                      : theme.colorScheme.secondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    child.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        if (!child.isFile) visit(child, depth + 1);
      }
    }

    visit(tree, 0);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.65,
        ),
        borderRadius: BorderRadius.circular(AppRadii.tile),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }
}

class _TreeNode {
  _TreeNode({required this.name, required this.isFile});

  final String name;
  final bool isFile;
  final Map<String, _TreeNode> children = {};
}
