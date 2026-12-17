import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../services/acp_session.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../../ui/design_tokens.dart';
import 'pane_empty.dart';

/// The agent's plan as a list, with how much of it is done.
class PlanPane extends StatelessWidget {
  const PlanPane({super.key, required this.plan});

  final List<AcpPlanEntry> plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final plan = this.plan;
    if (plan.isEmpty) {
      return PaneEmpty(
        icon: Icons.route_outlined,
        title: s.t('workspace.noPlan'),
        body: s.t('workspace.noPlanHint'),
      );
    }
    final completed = plan.where((entry) => entry.status == 'completed').length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.t(
                  'workspace.progress',
                  args: {'done': completed, 'total': plan.length},
                ),
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: completed / plan.length,
                  minHeight: 5,
                  backgroundColor: theme.colorScheme.outline.withValues(
                    alpha: 0.3,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
            itemCount: plan.length,
            itemBuilder: (context, index) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: PlanEntryTile(entry: plan[index]),
            ),
          ),
        ),
      ],
    );
  }
}

/// One step of a plan: done, in progress, or not started.
class PlanEntryTile extends StatelessWidget {
  const PlanEntryTile({super.key, required this.entry});

  final AcpPlanEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = switch (entry.status) {
      'completed' => AppColors.teal,
      'inProgress' => AppColors.cyan,
      _ => theme.colorScheme.outline,
    };
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      radius: AppRadii.tile,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              switch (entry.status) {
                'completed' => Icons.check_circle_rounded,
                'inProgress' => Icons.pending_rounded,
                _ => Icons.radio_button_unchecked_rounded,
              },
              size: 18,
              color: color,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              entry.content,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.35),
            ),
          ),
          if (entry.priority == 'high') ...[
            const SizedBox(width: 8),
            StatusPill(
              label: AppStrings.current.t('acp.high'),
              color: AppColors.amber,
            ),
          ],
        ],
      ),
    );
  }
}
