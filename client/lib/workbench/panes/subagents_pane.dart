import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/subagent.dart';
import '../../ui/app_widgets.dart';
import '../../ui/design_tokens.dart';
import '../../widgets/subagent_detail.dart';
import 'pane_empty.dart';

/// The task's subagents. Each one opens to what it was asked and what it
/// found; the one the conversation pointed at opens on its own.
class SubagentsPane extends StatelessWidget {
  const SubagentsPane({
    super.key,
    required this.subagents,
    this.focusedId,
    this.focusRevision = 0,
  });

  final List<SubagentInfo> subagents;

  /// The subagent the conversation asked to see, when there is one.
  final String? focusedId;

  /// Counts focus requests, so asking for the same one again (after the user
  /// folded it) is still honoured.
  final int focusRevision;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.current;
    final subagents = this.subagents;
    if (subagents.isEmpty) {
      return PaneEmpty(
        icon: Icons.groups_outlined,
        title: s.t('workbench.noSubagents'),
        body: s.t('workbench.noSubagentsHint'),
      );
    }
    return FocusTraversalGroup(
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 14),
        itemCount: subagents.length,
        itemBuilder: (context, index) {
          final subagent = subagents[index];
          final focused = focusedId == subagent.id;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: SubagentCard(
              // A new focus request rebuilds the card expanded; anything
              // else keeps the state the user left it in.
              key: ValueKey(
                'subagent-${subagent.id}-${focused ? focusRevision : ''}',
              ),
              subagent: subagent,
              initiallyExpanded: focused,
            ),
          );
        },
      ),
    );
  }
}

/// One subagent and, once opened, its prompt, result and metadata.
class SubagentCard extends StatelessWidget {
  const SubagentCard({
    super.key,
    required this.subagent,
    this.initiallyExpanded = false,
  });

  final SubagentInfo subagent;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = subagentColor(subagent.status);
    return SurfaceCard(
      padding: EdgeInsets.zero,
      radius: AppRadii.card,
      material: true,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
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
            child: Icon(subagentIcon(subagent.status), size: 17, color: color),
          ),
          title: Text(
            subagent.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(height: 1.3),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusPill(
                  label: subagentStatusLabel(subagent.status),
                  color: color,
                ),
                if (subagent.agentType != null)
                  Text(
                    subagent.agentType!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                  ),
              ],
            ),
          ),
          children: [SubagentDetailView(subagent: subagent, showHeader: false)],
        ),
      ),
    );
  }
}
