import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../ui/app_theme.dart';
import '../task_controller.dart';

/// How the task of a tab is doing, as far as the workbench around the
/// conversation shows it.
enum TabState { idle, connecting, busy, waiting, paused, failed }

/// The tab state of [controller]: what the user would want to know without
/// reading the conversation. Waiting for the user comes first: it is what
/// they have to act on.
TabState tabStateOf(TaskController controller) {
  if (controller.pendingApprovals.isNotEmpty) return TabState.waiting;
  if (controller.suspended) return TabState.paused;
  if (controller.connecting) return TabState.connecting;
  if (controller.error != null) return TabState.failed;
  if (controller.busy) return TabState.busy;
  return TabState.idle;
}

/// How a state is said, with what it is drawn in.
({String label, Color color, bool spinning}) tabStateLabel(
  BuildContext context,
  TabState state,
) {
  final theme = Theme.of(context);
  final s = AppStrings.current;
  return switch (state) {
    TabState.waiting => (
      label: s.t('workbench.waitingHint'),
      color: AppColors.amber,
      spinning: false,
    ),
    TabState.paused => (
      label: s.t('workbench.paused'),
      color: AppColors.amber,
      spinning: false,
    ),
    TabState.connecting => (
      label: s.t('acp.starting'),
      color: AppColors.cyan,
      spinning: true,
    ),
    TabState.failed => (
      label: s.t('acp.disconnected'),
      color: theme.colorScheme.error,
      spinning: false,
    ),
    TabState.busy => (
      label: s.t('acp.statusInProgress'),
      color: AppColors.cyan,
      spinning: true,
    ),
    TabState.idle => (
      label: s.t('acp.connected'),
      color: AppColors.teal,
      spinning: false,
    ),
  };
}
