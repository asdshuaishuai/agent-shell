import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../services/acp_session.dart';
import '../../ui/app_theme.dart';
import '../task_controller.dart';
import 'task_settings_view.dart';

/// Where the user writes to the agent of a task.
///
/// The text stays with [input] whoever owns it, so a task can keep its unsent
/// draft while another one is in front. Under the text it says which model
/// the task runs on, and what else can be changed, when the agent has such
/// a thing and there is room to say it.
class TaskComposer extends StatelessWidget {
  const TaskComposer({
    super.key,
    required this.controller,
    required this.input,
    this.compact = false,
    this.onSettings,
  });

  final TaskController controller;
  final TextEditingController input;

  /// A short composer, for when there is little room: then it says nothing
  /// of the settings.
  final bool compact;

  /// Opens the settings of the task: the model among them. Null where there
  /// is nowhere to show them.
  final VoidCallback? onSettings;

  /// Room the chips need beside each other: the model always, then how hard
  /// the agent thinks, then what it asks about.
  static const roomForThinking = 440.0;
  static const roomForPermission = 600.0;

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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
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
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 10,
                          ),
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
                                        colors: [
                                          AppColors.violet,
                                          AppColors.cyan,
                                        ],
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
                                          : theme.colorScheme.onSurface
                                                .withValues(alpha: 0.35),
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
                // The chips are what is chosen last, not another place to type:
                // a task that is not ready can still say what it will run on.
                if (!compact && onSettings != null) _chips(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// What the task runs on, as small chips that open the settings: the model
  /// always, and how hard the agent thinks and what it asks about as there
  /// is room for them.
  Widget _chips(BuildContext context) {
    final settings = controller.settings;
    final s = AppStrings.current;
    final model = settings?[AcpSettingIds.model];
    final thinking = settings?[AcpSettingIds.thinking];
    final permission = settings?[AcpSettingIds.permission];
    final chips = <({IconData icon, String label, Key key, bool busy})>[
      if (modelLabel(settings) case final name?)
        (
          icon: Icons.memory_rounded,
          label: name,
          key: const ValueKey('composer-model-chip'),
          busy: model?.changing ?? false,
        ),
      if (thinking?.value case final value?)
        if (thinking!.options.isNotEmpty)
          (
            icon: Icons.psychology_alt_outlined,
            label: choiceName(s, thinking, value),
            key: const ValueKey('composer-thinking-chip'),
            busy: thinking.changing,
          ),
      if (permission?.value case final value?)
        if (permission!.options.isNotEmpty)
          (
            icon: Icons.shield_outlined,
            label: choiceName(s, permission, value),
            key: const ValueKey('composer-permission-chip'),
            busy: permission.changing,
          ),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 10, right: 4, bottom: 2),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // One chip is never let go of: which model is in effect is the
          // one thing the task should always say.
          final room = constraints.maxWidth;
          final shown =
              chips.length == 1 || room >= TaskComposer.roomForPermission
              ? chips.length
              : room >= TaskComposer.roomForThinking
              ? 2
              : 1;
          return Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final chip in chips.take(shown))
                _ComposerChip(
                  key: chip.key,
                  icon: chip.icon,
                  label: chip.label,
                  busy: chip.busy,
                  onTap: onSettings,
                ),
            ],
          );
        },
      ),
    );
  }
}

/// One thing the task runs on, as a small pill that opens the settings.
class _ComposerChip extends StatelessWidget {
  const _ComposerChip({
    super.key,
    required this.icon,
    required this.label,
    required this.busy,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.7);
    return Material(
      color: theme.colorScheme.onSurface.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(9, 4, 6, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                )
              else
                Icon(icon, size: 13, color: muted),
              const SizedBox(width: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: muted),
              ),
              Icon(
                Icons.expand_more_rounded,
                size: 15,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
