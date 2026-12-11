part of 'acp_mini_app_page.dart';

/// Decode each agent-supplied image once per AcpImage instance; streaming
/// rebuilds must not allocate a new bitmap every frame.
final Expando<Uint8List> _decodedImageCache = Expando<Uint8List>();

/// Chat timeline cards (user/agent/thought/tool/plan/permission/...).
///
/// Kept as an extension in the same library so the cards can read the page's
/// private state without widening its public surface.
extension _AcpChatCards on _AcpMiniAppPageState {
  Widget _itemWidget(ChatItem item, bool wide) {
    return switch (item.kind) {
      ChatItemKind.user => _userBubble(item),
      ChatItemKind.agent => _agentBubble(item),
      ChatItemKind.thought => _thoughtBubble(item),
      ChatItemKind.system => _systemChip(item),
      ChatItemKind.notice => _noticeCard(item),
      ChatItemKind.tool => _toolCard(item, wide),
      ChatItemKind.plan => _planCard(item),
      ChatItemKind.a2ui => _a2uiCard(item),
      ChatItemKind.permission => _permissionCard(item),
      ChatItemKind.error => _errorCard(item),
      ChatItemKind.image => _imageCard(item),
      ChatItemKind.resource => _resourceCard(item),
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
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppColors.violet, Color(0xFF5B8CFF)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(6),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(20),
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.violet.withValues(alpha: 0.22),
                blurRadius: 18,
                offset: const Offset(0, 7),
              ),
            ],
          ),
          child: SelectableText(
            item.text,
            style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white),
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
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: theme.brightness == Brightness.dark
                ? const Color(0xFF171D2B).withValues(alpha: 0.94)
                : theme.colorScheme.surface.withValues(alpha: 0.95),
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(6),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(20),
            ),
            border: Border.all(
              color: theme.colorScheme.outline.withValues(alpha: 0.7),
            ),
          ),
          child: _markdown(item.text),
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
              Align(
                alignment: Alignment.centerLeft,
                child: _markdown(item.text),
              ),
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

  Widget _toolCard(ChatItem item, bool wide) {
    final theme = Theme.of(context);
    final status = item.status ?? '';
    final color = switch (status) {
      'completed' => AppColors.teal,
      'failed' => theme.colorScheme.error,
      'inProgress' => AppColors.cyan,
      _ => theme.colorScheme.outline,
    };
    final visibleDiffs = wide ? const <AcpDiff>[] : item.diffs;
    final hasDetails =
        item.toolTexts.isNotEmpty ||
        visibleDiffs.isNotEmpty ||
        item.images.isNotEmpty ||
        item.resources.isNotEmpty ||
        item.rawInput != null ||
        item.rawOutput != null;

    final leading = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Icon(_toolIcon(item.toolKind), size: 18, color: color),
    );

    final header = Row(
      children: [
        leading,
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            item.title ?? AppStrings.current.t('acp.tool'),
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
                  initiallyExpanded: visibleDiffs.isNotEmpty,
                  tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                  leading: leading,
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.title ?? AppStrings.current.t('acp.tool'),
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
                          child: _markdown(text),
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
                      _JsonBlock(
                        label: AppStrings.current.t('acp.input'),
                        value: item.rawInput,
                      ),
                    if (item.rawOutput != null)
                      _JsonBlock(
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

  static IconData _toolIcon(String? kind) => switch (kind) {
    'edit' => Icons.edit_outlined,
    'delete' => Icons.delete_outline,
    'move' => Icons.drive_file_move_outline,
    'search' => Icons.search,
    'execute' => Icons.terminal,
    'think' => Icons.psychology_outlined,
    _ => Icons.build_outlined,
  };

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
                Text(
                  AppStrings.current.t('acp.plan'),
                  style: theme.textTheme.titleSmall,
                ),
                const Spacer(),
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
    final dark = theme.brightness == Brightness.dark;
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
                    borderRadius: BorderRadius.circular(11),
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
                          'acp.waitingApproval',
                          args: {'tool': request.toolName},
                        ),
                        style: theme.textTheme.titleSmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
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
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    onPressed: item.resolvingPermission
                        ? null
                        : () => _cancelPermission(item),
                    child: Text(AppStrings.current.t('common.cancel')),
                  ),
                  for (final option in request.options)
                    option.kind.contains('allow')
                        ? FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                            ),
                            onPressed: item.resolvingPermission
                                ? null
                                : () => _respondPermission(item, option),
                            child: Text(option.name),
                          )
                        : OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                            ),
                            onPressed: item.resolvingPermission
                                ? null
                                : () => _respondPermission(item, option),
                            child: Text(option.name),
                          ),
                ],
              ),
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
      borderRadius: BorderRadius.circular(16),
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
              borderRadius: BorderRadius.circular(11),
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
