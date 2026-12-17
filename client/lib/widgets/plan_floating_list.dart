import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../services/acp_session.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';
import '../ui/design_tokens.dart';

/// Plan list pinned to the top-right of the chat area.
///
/// It lives inside the chat stack rather than the workspace pane so phones and
/// wide layouts get the same control. Tapping outside closes the panel.
class PlanFloatingList extends StatefulWidget {
  const PlanFloatingList({super.key, required this.plan});

  final List<AcpPlanEntry> plan;

  @override
  State<PlanFloatingList> createState() => _PlanFloatingListState();
}

class _PlanFloatingListState extends State<PlanFloatingList> {
  bool _open = false;

  @override
  void didUpdateWidget(covariant PlanFloatingList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.plan.isEmpty && _open) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.plan.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final completed = widget.plan
        .where((entry) => entry.status == 'completed')
        .length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final panelWidth = math.min(
          360.0,
          math.max(0.0, constraints.maxWidth - 28),
        );
        final panelHeight = math.max(
          0.0,
          math.min(420.0, constraints.maxHeight - 76),
        );
        return Stack(
          children: [
            if (_open)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _open = false),
                  child: const SizedBox.expand(),
                ),
              ),
            Positioned(
              top: 8,
              right: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Material(
                    color: theme.colorScheme.surface,
                    elevation: _open ? 8 : 3,
                    shadowColor: Colors.black26,
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: theme.colorScheme.outline.withValues(alpha: 0.7),
                      ),
                    ),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: () => setState(() => _open = !_open),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.account_tree_outlined,
                              size: 17,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 7),
                            Text(
                              s.t('workspace.plan'),
                              style: theme.textTheme.labelMedium,
                            ),
                            const SizedBox(width: 7),
                            Text(
                              '$completed/${widget.plan.length}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.55,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_open) ...[
                    const SizedBox(height: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: panelWidth,
                        maxHeight: panelHeight,
                      ),
                      child: _PlanPanel(
                        plan: widget.plan,
                        onClose: () => setState(() => _open = false),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PlanPanel extends StatelessWidget {
  const _PlanPanel({required this.plan, required this.onClose});

  final List<AcpPlanEntry> plan;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final completed = plan.where((entry) => entry.status == 'completed').length;
    final progress = plan.isEmpty ? 0.0 : completed / plan.length;
    return Material(
      color: theme.colorScheme.surface,
      elevation: 4,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(AppRadii.panel),
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadii.panel),
          border: Border.all(
            color: theme.colorScheme.outline.withValues(alpha: 0.55),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Icon(
                    Icons.route_outlined,
                    size: 17,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      s.t(
                        'workspace.progress',
                        args: {'done': completed, 'total': plan.length},
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: s.t('common.close'),
                    visualDensity: VisualDensity.compact,
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  backgroundColor: theme.colorScheme.outline.withValues(
                    alpha: 0.3,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                itemCount: plan.length,
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _PlanEntryTile(entry: plan[index]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlanEntryTile extends StatelessWidget {
  const _PlanEntryTile({required this.entry});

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
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      radius: 14,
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
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.35),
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
