import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../widgets/usage_sheet.dart';
import '../task_controller.dart';

/// How full the task's context is and what its turn has used.
class UsagePane extends StatelessWidget {
  const UsagePane({super.key, required this.controller});

  final TaskController controller;

  @override
  Widget build(BuildContext context) {
    final usage = controller.usage;
    final s = AppStrings.current;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      children: [
        ContextUsageCard(used: usage?.used ?? 0, size: usage?.size ?? 0),
        if (controller.turnTotal > 0 ||
            controller.turnInput > 0 ||
            controller.turnOutput > 0 ||
            controller.turnCachedRead > 0 ||
            controller.turnCachedWrite > 0 ||
            controller.turnThought > 0) ...[
          const SizedBox(height: 12),
          SessionTokens(
            input: controller.turnInput,
            output: controller.turnOutput,
            total: controller.turnTotal,
            cachedRead: controller.turnCachedRead,
            cachedWrite: controller.turnCachedWrite,
            thought: controller.turnThought,
          ),
        ],
        const SizedBox(height: 12),
        Text(
          s.t('usage.note'),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurface
                .withValues(alpha: 0.5),
            height: 1.4,
          ),
        ),
      ],
    );
  }
}
