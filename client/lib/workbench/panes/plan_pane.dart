import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../services/acp_session.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../../ui/design_tokens.dart';
import '../chat_item.dart';
import 'pane_empty.dart';

/// The agent's plan as a list, with how much of it is done.
class PlanPane extends StatelessWidget {
  const PlanPane({super.key, required this.plan, this.plans = const []});

  final List<AcpPlanEntry> plan;
  final List<ChatItem> plans;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.current;
    final plans = this.plans.isEmpty
        ? [ChatItem(kind: ChatItemKind.plan, plan: plan)]
        : this.plans;
    final visible = plans
        .where((item) => item.plan.isNotEmpty || item.text.isNotEmpty)
        .toList(growable: false);
    if (visible.isEmpty) {
      return PaneEmpty(
        icon: Icons.route_outlined,
        title: s.t('workspace.noPlan'),
        body: s.t('workspace.noPlanHint'),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
      children: [
        for (final item in visible) ...[
          _PlanSection(item: item),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _PlanSection extends StatelessWidget {
  const _PlanSection({required this.item});

  final ChatItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final completed = item.plan
        .where((entry) => entry.status == 'completed')
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          item.planId == null
              ? s.t('acp.plan')
              : s.t('acp.planId', args: {'id': item.planId}),
          style: theme.textTheme.labelMedium,
        ),
        if (item.plan.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            s.t(
              'workspace.progress',
              args: {'done': completed, 'total': item.plan.length},
            ),
            style: theme.textTheme.labelMedium,
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: completed / item.plan.length,
              minHeight: 5,
              backgroundColor: theme.colorScheme.outline.withValues(alpha: 0.3),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (item.text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SelectableText(item.text),
          ),
        for (final entry in item.plan)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: PlanEntryTile(entry: entry),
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
