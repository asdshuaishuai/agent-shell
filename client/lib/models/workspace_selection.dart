/// A workspace, optionally with a task/session to resume.
class WorkspaceSelection {
  const WorkspaceSelection({
    required this.cwd,
    required this.workspaceName,
    this.sessionId,
    this.taskTitle,
  });

  final String cwd;
  final String workspaceName;
  final String? sessionId;
  final String? taskTitle;

  bool get isNewTask => sessionId == null;
}
