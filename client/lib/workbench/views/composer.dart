import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../ui/app_theme.dart';
import '../task_controller.dart';

/// Where the user writes to the agent of a task.
///
/// The text stays with [input] whoever owns it, so a task can keep its unsent
/// draft while another one is in front.
class TaskComposer extends StatelessWidget {
  const TaskComposer({
    super.key,
    required this.controller,
    required this.input,
    this.compact = false,
  });

  final TaskController controller;
  final TextEditingController input;

  /// A short composer, for when the keyboard leaves little room.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _build(context),
    );
  }

  Future<void> _send() async {
    final text = input.text.trim();
    if (text.isEmpty || !controller.canSend) return;
    input.clear();
    await controller.send(text);
  }

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final ready = controller.session != null;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 4, 6, 4),
            decoration: BoxDecoration(
              color: theme.brightness == Brightness.dark
                  ? const Color(0xFF171D2B).withValues(alpha: 0.96)
                  : theme.colorScheme.surface.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: theme.colorScheme.outline.withValues(alpha: 0.75),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: theme.brightness == Brightness.dark ? 0.3 : 0.06,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    minLines: 1,
                    maxLines: compact ? 2 : 5,
                    textInputAction: TextInputAction.newline,
                    enabled: ready,
                    decoration: InputDecoration(
                      hintText: AppStrings.current.t('acp.composerHint'),
                      filled: false,
                      isDense: true,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: input,
                  builder: (context, value, _) {
                    final sendEnabled =
                        ready &&
                        !controller.busy &&
                        value.text.trim().isNotEmpty;
                    return Semantics(
                      button: true,
                      enabled: sendEnabled,
                      label: AppStrings.current.t('common.send'),
                      child: ClipOval(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: sendEnabled
                                ? const LinearGradient(
                                    colors: [AppColors.violet, AppColors.cyan],
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                  )
                                : null,
                            color: sendEnabled
                                ? null
                                : theme.colorScheme.surfaceContainerHighest,
                            shape: BoxShape.circle,
                          ),
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: sendEnabled ? _send : null,
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 20,
                                  color: sendEnabled
                                      ? Colors.white
                                      : theme.colorScheme.onSurface.withValues(
                                          alpha: 0.35,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
