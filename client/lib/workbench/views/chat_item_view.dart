import 'dart:convert';
import 'dart:typed_data';

import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_strings.dart';
import '../../services/acp_session.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../../ui/design_tokens.dart';
import '../../widgets/diff_view.dart';
import '../../widgets/structured_diff_view.dart';
import '../chat_item.dart';
import '../panes/output_pane.dart';
import '../task_controller.dart';
import '../workspace_change.dart';
import 'code_highlighter.dart';
import 'file_change_view.dart';
import 'json_block.dart';
import 'markdown_text.dart';

/// One entry of a conversation, drawn.
///
/// The entry is updated in place while the agent streams into it and while a
/// tool call is completed. The conversation view rebuilds this widget with
/// every change of the task, which is what keeps it current.
class ChatItemView extends StatefulWidget {
  const ChatItemView({
    super.key,
    required this.item,
    required this.controller,
    required this.highlighter,
    this.wide = false,
    this.streaming = false,
    this.onOpenDiff,
  });

  final ChatItem item;
  final TaskController controller;

  /// Shared with the conversation, which owns the highlight cache.
  final CodeHighlighter highlighter;

  /// A wide layout reads as a page: the ask is a block, the answer is text,
  /// a tool call is one line, and a file's change is shown in a tab.
  final bool wide;

  /// The agent is still appending to this entry.
  final bool streaming;

  /// Asks to show how the task changed the file at this path, in a tab.
  final ValueChanged<String>? onOpenDiff;

  @override
  State<ChatItemView> createState() => _ChatItemViewState();
}

class _ChatItemViewState extends State<ChatItemView> {
  final Map<String, Widget> _markdownCache = {};
  Brightness? _markdownBrightness;

  Widget _markdownOf(String text) {
    final brightness = Theme.of(context).brightness;
    if (_markdownBrightness != brightness) {
      _markdownBrightness = brightness;
      _markdownCache.clear();
    }
    final cached = _markdownCache[text];
    if (cached != null) return cached;
    final rendered = agentMarkdown(text, widget.highlighter.around(context));
    _markdownCache[text] = rendered;
    if (_markdownCache.length > 16) {
      _markdownCache.remove(_markdownCache.keys.first);
    }
    return rendered;
  }

  Widget _withStreamingCaret(Widget child) {
    if (!widget.streaming) return child;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: child),
        Padding(
          padding: const EdgeInsets.only(left: 3, top: 3),
          child: Semantics(
            label: AppStrings.current.t('acp.streaming'),
            child: Container(
              width: 2,
              height: 14,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final wide = widget.wide;
    if (wide) {
      return switch (item.kind) {
        ChatItemKind.user => _widePrompt(item),
        ChatItemKind.agent => _wideText(item),
        ChatItemKind.thought => _wideThought(item),
        ChatItemKind.tool => _wideTool(item),
        // The page leaves the plan to a panel; the caller takes its entries
        // out of what is listed.
        ChatItemKind.system => _systemChip(item),
        ChatItemKind.notice => _noticeCard(item),
        ChatItemKind.permission => _permissionCard(item),
        ChatItemKind.error => _errorCard(item),
        ChatItemKind.image => _imageCard(item),
        ChatItemKind.resource => _resourceCard(item),
        ChatItemKind.terminal => _terminalCard(item),
        ChatItemKind.background => _backgroundCard(item),
        ChatItemKind.a2ui => _a2uiCard(item),
        ChatItemKind.plan => const SizedBox.shrink(),
      };
    }
    return switch (item.kind) {
      ChatItemKind.user => _userBubble(item),
      ChatItemKind.agent => _agentBubble(item),
      ChatItemKind.thought => _thoughtBubble(item),
      ChatItemKind.system => _systemChip(item),
      ChatItemKind.notice => _noticeCard(item),
      ChatItemKind.tool => _toolCard(item),
      ChatItemKind.plan => _planCard(item),
      ChatItemKind.a2ui => _a2uiCard(item),
      ChatItemKind.permission => _permissionCard(item),
      ChatItemKind.error => _errorCard(item),
      ChatItemKind.image => _imageCard(item),
      ChatItemKind.resource => _resourceCard(item),
      ChatItemKind.terminal => _terminalCard(item),
      ChatItemKind.background => _backgroundCard(item),
    };
  }

  Widget _userBubble(ChatItem item) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(AppRadii.card),
              topRight: Radius.circular(AppSpacing.xs),
              bottomLeft: Radius.circular(AppRadii.card),
              bottomRight: Radius.circular(AppRadii.card),
            ),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.14),
            ),
          ),
          child: _messageBody(
            item,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ),
        ),
      ),
    );
  }

  Widget _agentBubble(ChatItem item) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 640),
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(AppSpacing.xs),
              topRight: Radius.circular(AppRadii.card),
              bottomLeft: Radius.circular(AppRadii.card),
              bottomRight: Radius.circular(AppRadii.card),
            ),
            border: Border.all(
              color: theme.colorScheme.outline.withValues(alpha: 0.5),
            ),
          ),
          child: _withStreamingCaret(_messageBody(item)),
        ),
      ),
    );
  }

  Widget _thoughtBubble(ChatItem item) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        padding: EdgeInsets.zero,
        // The tile paints its ink on the card, so the card has to be the
        // Material it finds.
        material: true,
        child: Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            leading: Icon(
              Icons.psychology_outlined,
              color: theme.colorScheme.primary,
            ),
            title: Text(
              AppStrings.current.t('acp.thinking'),
              style: theme.textTheme.titleSmall,
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(alignment: Alignment.centerLeft, child: _messageBody(item)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _systemChip(ChatItem item) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withValues(
              alpha: 0.7,
            ),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: theme.colorScheme.outline.withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.check_circle_outline,
                size: 13,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  item.text,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolCard(ChatItem item) {
    final theme = Theme.of(context);
    final status = item.status ?? '';
    final color = switch (status) {
      'completed' => AppColors.teal,
      'failed' => theme.colorScheme.error,
      'inProgress' => AppColors.cyan,
      _ => theme.colorScheme.outline,
    };
    final visibleDiffs = item.diffs;
    final hasDetails =
        item.toolTexts.isNotEmpty ||
        visibleDiffs.isNotEmpty ||
        item.structuredDiffs.isNotEmpty ||
        item.images.isNotEmpty ||
        item.resources.isNotEmpty ||
        item.toolContent?.any(
              (block) =>
                  block['type'] == 'terminal' || block['type'] == 'session',
            ) ==
            true ||
        item.rawInput != null ||
        item.rawOutput != null;

    final leading = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadii.icon),
      ),
      child: Icon(operationIcon(item.toolKind), size: 18, color: color),
    );

    final header = Row(
      children: [
        leading,
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            item.toolTitle ?? AppStrings.current.t('acp.tool'),
            style: theme.textTheme.titleSmall,
          ),
        ),
        if (status.isNotEmpty)
          StatusPill(label: _statusLabel(status), color: color),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        padding: EdgeInsets.zero,
        material: true,
        child: hasDetails
            ? Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  initiallyExpanded:
                      visibleDiffs.isNotEmpty ||
                      item.structuredDiffs.isNotEmpty,
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                  leading: leading,
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.toolTitle ?? AppStrings.current.t('acp.tool'),
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      if (status.isNotEmpty)
                        StatusPill(label: _statusLabel(status), color: color),
                    ],
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final text in item.toolTexts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _markdownOf(text),
                        ),
                      ),
                    for (final diff in visibleDiffs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: DiffView(
                          path: diff.path,
                          oldText: diff.oldText,
                          newText: diff.newText,
                        ),
                      ),
                    for (final diff in item.structuredDiffs)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: StructuredDiffView(diff: diff),
                      ),
                    for (final block in item.toolContent ?? const [])
                      if (block['type'] == 'terminal' ||
                          block['type'] == 'session')
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: _referenceTile(block),
                        ),
                    for (final image in item.images)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _imageContent(image, maxHeight: 180),
                      ),
                    for (final resource in item.resources)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: _resourceTile(resource),
                      ),
                    if (item.rawInput != null)
                      JsonBlock(
                        label: AppStrings.current.t('acp.input'),
                        value: item.rawInput,
                      ),
                    if (item.rawOutput != null)
                      JsonBlock(
                        label: AppStrings.current.t('acp.output'),
                        value: item.rawOutput,
                      ),
                  ],
                ),
              )
            : Padding(padding: const EdgeInsets.all(14), child: header),
      ),
    );
  }

  static String _statusLabel(String status) => switch (status) {
    'pending' => AppStrings.current.t('acp.statusPending'),
    'inProgress' => AppStrings.current.t('acp.statusInProgress'),
    'completed' => AppStrings.current.t('acp.statusCompleted'),
    'failed' => AppStrings.current.t('acp.statusFailed'),
    _ => AppStrings.current.t('acp.statusUnknown'),
  };

  // -------------------------------------------------------------------------
  // The wide transcript: a page, read from the top.

  /// What the user asked, as a block across the column. On a desk a turn
  /// reads top down, so the ask does not sit off to the right.
  Widget _widePrompt(ChatItem item) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final tint = theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 10),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md,
        ),
        decoration: BoxDecoration(
          color: tint.withValues(alpha: dark ? 0.12 : 0.06),
          borderRadius: BorderRadius.circular(AppRadii.tile),
          border: Border.all(color: tint.withValues(alpha: 0.12)),
        ),
        child: _messageBody(
          item,
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
        ),
      ),
    );
  }

  /// What the agent wrote, as text on the page rather than in a card.
  Widget _wideText(ChatItem item) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Align(
      alignment: Alignment.centerLeft,
      child: _withStreamingCaret(_messageBody(item)),
    ),
  );

  /// A thought as one line, which folds open on the thought itself.
  Widget _wideThought(ChatItem item) {
    final theme = Theme.of(context);
    return _fold(
      leading: Icon(
        Icons.psychology_outlined,
        size: 17,
        color: theme.colorScheme.primary,
      ),
      title: Text(
        AppStrings.current.t('acp.thinking'),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.7),
        ),
      ),
      children: [
        DefaultTextStyle.merge(
          style: TextStyle(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
            fontStyle: FontStyle.italic,
          ),
          child: _messageBody(item),
        ),
      ],
    );
  }

  /// A tool call as one line: what it did, the files it changed (each a way
  /// to its change) and how it went, when that is not simply done. What it
  /// has to say beyond that folds open under the line.
  Widget _wideTool(ChatItem item) {
    final theme = Theme.of(context);
    final status = item.status ?? '';
    final failed = status == 'failed' || status == 'error';
    final running = status == 'inProgress';
    final color = failed
        ? theme.colorScheme.error
        : running
        ? AppColors.cyan
        : status == 'completed'
        ? AppColors.teal
        : theme.colorScheme.outline;
    final open = widget.onOpenDiff;

    final details = <Widget>[
      for (final text in item.toolTexts)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _markdownOf(text),
        ),
      for (final image in item.images)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _imageContent(image, maxHeight: 240),
        ),
      for (final resource in item.resources)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _resourceTile(resource),
        ),
      for (final diff in item.structuredDiffs)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: StructuredDiffView(diff: diff),
        ),
      for (final block in item.toolContent ?? const [])
        if (block['type'] == 'terminal' || block['type'] == 'session')
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: _referenceTile(block),
          ),
      if (item.rawInput != null)
        JsonBlock(
          label: AppStrings.current.t('acp.input'),
          value: item.rawInput,
        ),
      if (item.rawOutput != null)
        JsonBlock(
          label: AppStrings.current.t('acp.output'),
          value: item.rawOutput,
        ),
    ];

    return _fold(
      leading: Icon(operationIcon(item.toolKind), size: 17, color: color),
      title: Row(
        children: [
          Expanded(
            child: Text(
              item.toolTitle ?? AppStrings.current.t('acp.tool'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                height: 1.3,
              ),
            ),
          ),
          for (final diff in item.diffs) ...[
            const SizedBox(width: 10),
            _FileChip(
              diff: diff,
              onTap: open == null ? null : () => open(diff.path),
            ),
          ],
          if (status.isNotEmpty && status != 'completed') ...[
            const SizedBox(width: 10),
            Text(
              _statusLabel(status),
              style: theme.textTheme.labelSmall?.copyWith(color: color),
            ),
          ],
        ],
      ),
      expanded: item.images.isNotEmpty || item.structuredDiffs.isNotEmpty,
      children: details,
    );
  }

  /// One line that folds open on [children]. With nothing under it the line
  /// stays shut.
  Widget _fold({
    required Widget leading,
    required Widget title,
    bool expanded = false,
    List<Widget> children = const [],
  }) {
    final theme = Theme.of(context);
    if (children.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            SizedBox(width: 17, child: leading),
            const SizedBox(width: 15),
            Expanded(child: title),
          ],
        ),
      );
    }
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.45);
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: Material(
        color: Colors.transparent,
        child: ExpansionTile(
          initiallyExpanded: expanded,
          dense: true,
          visualDensity: VisualDensity.compact,
          minTileHeight: 36,
          tilePadding: const EdgeInsets.symmetric(horizontal: 8),
          childrenPadding: const EdgeInsets.fromLTRB(40, 0, 12, 10),
          shape: const Border(),
          collapsedShape: const Border(),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          iconColor: muted,
          collapsedIconColor: muted,
          leading: leading,
          title: title,
          children: children,
        ),
      ),
    );
  }

  Widget _planCard(ChatItem item) {
    final theme = Theme.of(context);
    final total = item.plan.length;
    final completed = item.plan
        .where((entry) => entry.status == 'completed')
        .length;
    final progress = total == 0 ? 0.0 : completed / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.checklist_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.planId == null
                        ? AppStrings.current.t('acp.plan')
                        : AppStrings.current.t(
                            'acp.planId',
                            args: {'id': item.planId},
                          ),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                StatusPill(
                  label: '$completed / $total',
                  color: theme.colorScheme.primary,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: theme.colorScheme.outline.withValues(
                  alpha: 0.3,
                ),
              ),
            ),
            const SizedBox(height: 12),
            if (item.plan.isEmpty && item.text.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: _markdownOf(item.text),
              ),
            for (final entry in item.plan)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      switch (entry.status) {
                        'completed' => Icons.check_circle_rounded,
                        'inProgress' => Icons.pending_rounded,
                        _ => Icons.radio_button_unchecked_rounded,
                      },
                      size: 18,
                      color: switch (entry.status) {
                        'completed' => AppColors.teal,
                        'inProgress' => AppColors.cyan,
                        _ => theme.colorScheme.outline,
                      },
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        entry.content,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    if (entry.priority == 'high')
                      StatusPill(
                        label: AppStrings.current.t('acp.high'),
                        color: AppColors.amber,
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _a2uiCard(ChatItem item) {
    final theme = Theme.of(context);
    final surface = item.surface;
    if (surface == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        borderColor: theme.colorScheme.primary.withValues(alpha: 0.22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    Icons.auto_awesome_rounded,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'A2UI',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    letterSpacing: 0.6,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            A2uiSurface(surface: surface),
          ],
        ),
      ),
    );
  }

  Widget _permissionCard(ChatItem item) {
    final theme = Theme.of(context);
    final request = item.permission;
    if (request == null) return const SizedBox.shrink();
    final resolved = item.resolvedOption;
    final closed = item.permissionClosed;
    final dark = theme.brightness == Brightness.dark;
    final domain = item.domainPermission;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        color: AppColors.amber.withValues(alpha: dark ? 0.10 : 0.06),
        borderColor: AppColors.amber.withValues(alpha: 0.38),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppColors.amber.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(AppRadii.icon),
                  ),
                  child: const Icon(
                    Icons.gpp_maybe_outlined,
                    size: 18,
                    color: AppColors.amber,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.current.t('acp.permission'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: AppColors.amber,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        AppStrings.current.t(
                          closed
                              ? 'acp.permissionClosed'
                              : 'acp.waitingApproval',
                          args: {'tool': request.toolName},
                        ),
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (!closed) ...[
              if (domain?.description != null) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _markdownOf(domain!.description!),
                ),
              ],
              if (domain?.subject != null) ...[
                const SizedBox(height: 10),
                JsonBlock(
                  label: AppStrings.current.t('acp.permissionSubject'),
                  value: domain!.subject,
                ),
              ],
              const SizedBox(height: 12),
              if (resolved != null)
                Row(
                  children: [
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 16,
                      color: AppColors.teal,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        AppStrings.current.t(
                          'acp.selected',
                          args: {'option': resolved},
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                )
              else
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: Size(0, isTouchLayout(context) ? 44 : 34),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      onPressed: item.resolvingPermission
                          ? null
                          : () => widget.controller.cancelPermission(item),
                      child: Text(AppStrings.current.t('common.cancel')),
                    ),
                    for (final option in request.options)
                      option.kind.contains('allow')
                          ? FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: Size(
                                  0,
                                  isTouchLayout(context) ? 44 : 34,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                              ),
                              onPressed: item.resolvingPermission
                                  ? null
                                  : () => widget.controller.respondPermission(
                                      item,
                                      option,
                                    ),
                              child: Text(option.name),
                            )
                          : OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: Size(
                                  0,
                                  isTouchLayout(context) ? 44 : 34,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                              ),
                              onPressed: item.resolvingPermission
                                  ? null
                                  : () => widget.controller.respondPermission(
                                      item,
                                      option,
                                    ),
                              child: Text(option.name),
                            ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// Something the agent wants read that is not part of the conversation,
  /// such as an MCP server it could not start. It is the only thing in a new
  /// conversation, so it counts as content and is never covered by the empty
  /// state.
  Widget _noticeCard(ChatItem item) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        color: AppColors.amber.withValues(alpha: dark ? 0.10 : 0.06),
        borderColor: AppColors.amber.withValues(alpha: 0.38),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: AppColors.amber,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SelectableText(
                item.text,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorCard(ChatItem item) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        color: theme.colorScheme.errorContainer,
        borderColor: theme.colorScheme.error.withValues(alpha: 0.3),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: theme.colorScheme.error),
            const SizedBox(width: 10),
            Expanded(child: Text(item.text)),
          ],
        ),
      ),
    );
  }

  Widget _imageCard(ChatItem item) {
    final image = item.image;
    if (image == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        padding: const EdgeInsets.all(6),
        child: _imageContent(image, maxHeight: 340),
      ),
    );
  }

  Widget _imageDecodeError(AcpImage image) => Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      children: [
        const Icon(Icons.broken_image_outlined),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            AppStrings.current.t(
              'acp.imageDecodeFailed',
              args: {'mime': image.mimeType},
            ),
          ),
        ),
      ],
    ),
  );

  Widget _imageContent(AcpImage image, {required double maxHeight}) {
    var bytes = _decodedImageCache[image];
    if (bytes == null && image.data.length <= 8 * 1024 * 1024) {
      try {
        bytes = base64Decode(image.data);
        _decodedImageCache[image] = bytes;
      } on FormatException {
        bytes = null;
      }
    }
    if (bytes == null) return _imageDecodeError(image);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.card),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Image.memory(
          bytes,
          width: double.infinity,
          // Cap the decoded bitmap, not just the compressed bytes; a small
          // compressed image can still decode into a huge texture.
          cacheWidth: 1400,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) =>
              _imageDecodeError(image),
        ),
      ),
    );
  }

  Widget _resourceCard(ChatItem item) {
    final resource = item.resource;
    if (resource == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: _resourceTile(resource),
    );
  }

  Widget _messageBody(ChatItem item, {TextStyle? style}) {
    final children = <Widget>[
      if (item.text.isNotEmpty)
        style == null
            ? _markdownOf(item.text)
            : SelectableText(item.text, style: style),
      for (final block in item.messageContent ?? const [])
        if (acpImageFromContent(block) case final image?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _imageContent(image, maxHeight: 240),
          )
        else if (acpResourceFromContent(block) case final resource?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _resourceTile(resource),
          ),
    ];
    if (children.length == 1) return children.single;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _referenceTile(Map<String, dynamic> block) {
    final terminal = block['type'] == 'terminal';
    final id = block[terminal ? 'terminalId' : 'sessionId'];
    return SurfaceCard(
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          Icon(
            terminal ? Icons.terminal_rounded : Icons.account_tree_outlined,
            size: 17,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${AppStrings.current.t(terminal ? 'acp.terminal' : 'acp.childSession')}: ${id ?? ''}',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ],
      ),
    );
  }

  Widget _terminalCard(ChatItem item) {
    final theme = Theme.of(context);
    final bytes = item.terminalOutput ?? const <int>[];
    var output = utf8.decode(bytes, allowMalformed: true);
    final truncated = output.length > 200000;
    if (truncated) output = output.substring(output.length - 200000);
    final exit = item.terminalExitStatus;
    final exited = exit != null;
    final color = exited
        ? (exit['exitCode'] == 0 ? AppColors.teal : theme.colorScheme.error)
        : AppColors.cyan;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        padding: EdgeInsets.zero,
        material: true,
        child: Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            initiallyExpanded: true,
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            leading: Icon(Icons.terminal_rounded, color: color),
            title: Text(
              item.terminalCommand ?? AppStrings.current.t('acp.terminal'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
            subtitle: item.terminalCwd == null
                ? null
                : Text(
                    item.terminalCwd!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontFamily: 'monospace',
                    ),
                  ),
            trailing: StatusPill(
              label: exited
                  ? _terminalExitLabel(exit)
                  : AppStrings.current.t('acp.statusInProgress'),
              color: color,
            ),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            children: [
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 360),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadii.tile),
                ),
                child: SingleChildScrollView(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SelectableText(
                      output.isEmpty ? ' ' : output,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              ),
              if (truncated)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    AppStrings.current.t('acp.valueTruncated'),
                    style: theme.textTheme.labelSmall,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _backgroundCard(ChatItem item) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SurfaceCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.hourglass_top_rounded, color: AppColors.cyan),
                const SizedBox(width: 8),
                Text(
                  AppStrings.current.t('acp.backgroundWork'),
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final work in item.background)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    Icon(
                      switch (work['type']) {
                        'terminal' => Icons.terminal_rounded,
                        'tool_call' => Icons.handyman_outlined,
                        'subagent' => Icons.account_tree_outlined,
                        _ => Icons.work_outline_rounded,
                      },
                      size: 16,
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_backgroundTypeLabel(work['type'])}: '
                        '${work['terminalId'] ?? work['toolCallId'] ?? work['sessionId'] ?? ''}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _terminalExitLabel(Map<String, dynamic> exit) {
    final code = exit['exitCode'];
    if (code != null) {
      return AppStrings.current.t('acp.exitCode', args: {'code': '$code'});
    }
    final signal = exit['signal'];
    if (signal != null) {
      return AppStrings.current.t('acp.signal', args: {'signal': '$signal'});
    }
    return AppStrings.current.t('acp.statusCompleted');
  }

  String _backgroundTypeLabel(Object? type) => switch (type) {
    'terminal' => AppStrings.current.t('acp.terminal'),
    'tool_call' => AppStrings.current.t('acp.tool'),
    'subagent' => AppStrings.current.t('acp.subagent'),
    _ => AppStrings.current.t('acp.backgroundOther'),
  };

  Widget _resourceTile(AcpResource resource) {
    final theme = Theme.of(context);
    final size = resource.size;
    return SurfaceCard(
      onTap: resource.uri.startsWith('http')
          ? () => launchUrl(
              Uri.parse(resource.uri),
              mode: LaunchMode.externalApplication,
            )
          : null,
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: theme.colorScheme.secondary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(AppRadii.icon),
            ),
            child: Icon(
              Icons.insert_drive_file_outlined,
              size: 18,
              color: theme.colorScheme.secondary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  resource.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 3),
                Text(
                  size == null
                      ? resource.uri
                      : '${resource.uri} · ${(size / 1024).toStringAsFixed(1)} KB',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ),
          ),
          Icon(
            Icons.open_in_new_rounded,
            size: 16,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ],
      ),
    );
  }
}

// Decode each agent-supplied image once per AcpImage instance; streaming
// rebuilds must not allocate a new bitmap every frame.
final Expando<Uint8List> _decodedImageCache = Expando<Uint8List>();

/// A file a tool call changed, with how much of it: a way to its change.
class _FileChip extends StatelessWidget {
  const _FileChip({required this.diff, required this.onTap});

  final AcpDiff diff;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final change = WorkspaceFileChange(
      path: diff.path,
      oldText: diff.oldText,
      newText: diff.newText,
    );
    final style = theme.textTheme.labelSmall?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Tooltip(
      message: diff.path,
      waitDuration: const Duration(milliseconds: 500),
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 3, 8, 3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  fileChangeIcon(change.status),
                  size: 13,
                  color: fileChangeColor(context, change.status),
                ),
                const SizedBox(width: 5),
                Text(
                  diff.path.split('/').last,
                  style: style?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(width: 7),
                Text(
                  '+${change.additions}',
                  style: style?.copyWith(color: AppColors.teal),
                ),
                Text(
                  ' −${change.removals}',
                  style: style?.copyWith(color: theme.colorScheme.error),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
