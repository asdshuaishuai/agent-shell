import 'package:flutter/material.dart';

import '../../models/mini_app.dart';
import '../../models/subagent.dart';
import '../../models/workspace_selection.dart';
import 'task_registry.dart';

/// What the shells can ask the page for: what needs the user's answer first,
/// or a place on screen.
class WorkbenchActions {
  const WorkbenchActions({
    required this.newTask,
    required this.pickWorkspace,
    required this.select,
    required this.openTask,
    required this.closeTask,
    required this.retry,
    required this.updateToken,
    required this.showSubagent,
    required this.showAllSubagents,
    required this.showUsage,
    required this.showSettings,
    required this.showPalette,
    required this.showWaiting,
    required this.goHome,
  });

  /// Starts a task of [app]: in the workspace in front, or one the user
  /// picks when there is none.
  final Future<void> Function(MiniApp app) newTask;

  /// Starts a task of [app] in a workspace the user picks.
  final Future<void> Function(MiniApp app) pickWorkspace;

  /// Opens [selection] of [app]: in the task that already is it, or in a new
  /// one.
  final Future<void> Function(MiniApp app, WorkspaceSelection selection) select;

  final void Function(TaskEntry entry) openTask;
  final Future<void> Function(TaskEntry entry) closeTask;

  /// Starts the task over after it failed to connect.
  final Future<void> Function(TaskEntry entry) retry;

  /// Asks for the bridge token again after the bridge refused the one sent.
  final Future<void> Function(TaskEntry entry) updateToken;

  final void Function(TaskEntry entry, SubagentInfo subagent) showSubagent;
  final void Function(TaskEntry entry) showAllSubagents;
  final VoidCallback showUsage;

  /// Shows the model and settings of the task: in the bar beside the
  /// conversation, or on their own where there is none.
  final void Function(TaskEntry entry) showSettings;

  /// Opens the palette over the workbench.
  final VoidCallback showPalette;

  /// Brings the task that has waited for the user longest in front.
  final VoidCallback showWaiting;
  final VoidCallback goHome;
}
