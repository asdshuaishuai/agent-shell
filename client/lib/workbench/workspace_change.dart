/// What the transcript says the agent changed in its workspace.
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
