import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import '../../l10n/app_strings.dart';
import '../../widgets/remote_image.dart';
import '../../ui/design_tokens.dart';
import 'code_highlighter.dart';

/// Text an agent wrote, as Markdown. An image that is not loaded says so in
/// its place: the text that stands for it, or a placeholder.
Widget agentMarkdown(String text, CodeHighlighter highlighter) => MarkdownBody(
  data: text,
  selectable: true,
  shrinkWrap: true,
  syntaxHighlighter: highlighter,
  imageBuilder: (uri, title, alt) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.tile),
      child: RemoteImage(
        uri: uri,
        fallback: (context) => blockedImage(context, alt),
      ),
    ),
  ),
);

/// Stands in for an image that was not shown.
Widget blockedImage(BuildContext context, String? alt) {
  final theme = Theme.of(context);
  return Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(AppRadii.tile),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          Icons.image_not_supported_outlined,
          size: 16,
          color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            alt == null || alt.isEmpty ? AppStrings.current.t('acp.tool') : alt,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall,
          ),
        ),
      ],
    ),
  );
}
