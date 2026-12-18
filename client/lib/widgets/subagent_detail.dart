import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../l10n/app_strings.dart';
import '../models/subagent.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';
import '../ui/design_tokens.dart';

/// Right-side secondary window for a subagent on phones.
Future<void> showSubagentDetails(BuildContext context, SubagentInfo subagent) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: AppStrings.current.t('subagent.details'),
    barrierColor: Colors.black.withValues(alpha: 0.28),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      final size = MediaQuery.sizeOf(dialogContext);
      return SafeArea(
        child: Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Theme.of(dialogContext).colorScheme.surface,
            elevation: 18,
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(22),
            ),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: math.min(420, size.width * 0.92),
              height: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
                    child: Row(
                      children: [
                        const Icon(Icons.account_tree_outlined, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            AppStrings.current.t('subagent.details'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(dialogContext)
                                .textTheme
                                .titleMedium,
                          ),
                        ),
                        IconButton(
                          tooltip: AppStrings.current.t('common.close'),
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      ],
                    ),
                  ),
                  Divider(
                    height: 1,
                    color: Theme.of(dialogContext).colorScheme.outline
                        .withValues(alpha: 0.35),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
                      child: SubagentDetailView(subagent: subagent),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final offset = Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
      return SlideTransition(position: offset, child: child);
    },
  );
}

/// Names every subagent on a phone, where the rail shows icons only. Picking
/// one opens its detail window.
Future<void> showSubagentList(
  BuildContext pageContext,
  List<SubagentInfo> subagents,
) {
  final s = AppStrings.current;
  return showModalBottomSheet<void>(
    context: pageContext,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    s.t('subagent.list'),
                    style: Theme.of(sheetContext).textTheme.titleMedium,
                  ),
                ),
                StatusPill(label: '${subagents.length}', color: AppColors.cyan),
              ],
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 12),
              itemCount: subagents.length,
              itemBuilder: (context, index) => _SubagentListTile(
                subagent: subagents[index],
                // The sheet is on its way out by then; the page outlives it.
                onTap: () {
                  Navigator.of(context).pop();
                  unawaited(showSubagentDetails(pageContext, subagents[index]));
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _SubagentListTile extends StatelessWidget {
  const _SubagentListTile({required this.subagent, required this.onTap});

  final SubagentInfo subagent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = subagentColor(subagent.status);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            Icon(subagentIcon(subagent.status), size: 18, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                subagent.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            const SizedBox(width: 8),
            StatusPill(
              label: subagentStatusLabel(subagent.status),
              color: color,
            ),
          ],
        ),
      ),
    );
  }
}

class SubagentDetailView extends StatelessWidget {
  const SubagentDetailView({
    super.key,
    required this.subagent,
    this.showHeader = true,
  });

  final SubagentInfo subagent;
  final bool showHeader;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final color = subagentColor(subagent.status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showHeader)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  subagentIcon(subagent.status),
                  size: 20,
                  color: color,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  subagent.title,
                  style: theme.textTheme.titleSmall?.copyWith(height: 1.35),
                ),
              ),
              const SizedBox(width: 8),
              StatusPill(
                label: subagentStatusLabel(subagent.status),
                color: color,
              ),
            ],
          ),
        if (subagent.description != null &&
            subagent.description != subagent.title) ...[
          const SizedBox(height: 10),
          Text(
            subagent.description!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
              height: 1.4,
            ),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (subagent.agentType != null)
              _MetaChip(
                icon: Icons.smart_toy_outlined,
                label: subagent.agentType!,
              ),
            if (subagent.model != null)
              _MetaChip(icon: Icons.memory_rounded, label: subagent.model!),
            if (subagent.kind != null)
              _MetaChip(icon: Icons.category_outlined, label: subagent.kind!),
            if (subagent.sessionId != null)
              _MetaChip(
                icon: Icons.account_tree_outlined,
                label: '${s.t('acp.childSession')}: ${subagent.sessionId}',
              ),
            if (subagent.cwd != null)
              _MetaChip(
                icon: Icons.folder_outlined,
                label: '${s.t('acp.workingDirectory')}: ${subagent.cwd}',
              ),
          ],
        ),
        if (subagent.prompt != null) ...[
          const SizedBox(height: 16),
          _SectionLabel(s.t('subagent.prompt')),
          const SizedBox(height: 6),
          _CodeBlock(
            text: subagent.prompt!,
            maxHeight: 190,
            storageKey: '${subagent.id}-prompt',
          ),
        ],
        if (subagent.output != null) ...[
          const SizedBox(height: 16),
          _SectionLabel(s.t('subagent.output')),
          const SizedBox(height: 6),
          _CodeBlock(
            text: subagent.output!,
            maxHeight: 320,
            storageKey: '${subagent.id}-output',
          ),
        ],
      ],
    );
  }
}

IconData subagentIcon(SubagentStatus status) => switch (status) {
  SubagentStatus.completed => Icons.check_circle_rounded,
  SubagentStatus.failed => Icons.error_rounded,
  SubagentStatus.running => Icons.pending_rounded,
  SubagentStatus.pending => Icons.radio_button_unchecked_rounded,
};

Color subagentColor(SubagentStatus status) => switch (status) {
  SubagentStatus.completed => AppColors.teal,
  SubagentStatus.failed => AppColors.rose,
  SubagentStatus.running => AppColors.cyan,
  SubagentStatus.pending => AppColors.amber,
};

String subagentStatusLabel(SubagentStatus status) {
  final s = AppStrings.current;
  return switch (status) {
    SubagentStatus.completed => s.t('acp.statusCompleted'),
    SubagentStatus.failed => s.t('acp.statusFailed'),
    SubagentStatus.running => s.t('acp.statusInProgress'),
    SubagentStatus.pending => s.t('acp.statusPending'),
  };
}

class _MetaChip extends StatelessWidget {
  const _MetaChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 13,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text.toUpperCase(),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
        letterSpacing: 0.8,
      ),
    );
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock({
    required this.text,
    required this.maxHeight,
    required this.storageKey,
  });

  final String text;
  final double maxHeight;
  final String storageKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const maxChars = 16000;
    final clipped = text.length > maxChars;
    final display = clipped ? '${text.substring(0, maxChars)}\n\n…' : text;
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: theme.brightness == Brightness.dark ? 0.2 : 0.3,
        ),
        borderRadius: BorderRadius.circular(AppRadii.tile),
        border: Border.all(
          color: theme.colorScheme.outline.withValues(alpha: 0.3),
        ),
      ),
      child: SingleChildScrollView(
        key: PageStorageKey<String>('$storageKey-v'),
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: SelectableText(
          display,
          style: theme.textTheme.bodySmall?.copyWith(
            fontFamily: 'monospace',
            fontSize: 11.5,
            height: 1.45,
          ),
        ),
      ),
    );
  }
}
