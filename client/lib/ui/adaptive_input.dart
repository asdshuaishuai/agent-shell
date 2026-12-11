import 'package:flutter/foundation.dart';

import 'dart:async';

import 'package:flutter/material.dart';

/// Phones get a keyboard-safe bottom sheet; tablets and desktop keep the
/// dialog so the form does not cover the whole screen.
bool useInputSheet(BuildContext context) {
  if (kIsWeb) return false;
  final mobile =
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;
  return mobile && MediaQuery.sizeOf(context).shortestSide < 600;
}

/// Shows [formBuilder] in a dialog or a modal sheet, depending on the device.
///
/// [onSubmit] validates and builds the result. Returning `null` keeps the
/// form open, so callers can use their existing `Form.validate()` logic.
///
/// Text controllers used by the form are handed over with [controllers] and
/// disposed here: the route is still built while it animates out, so they
/// must outlive the `pop`.
Future<T?> showAdaptiveForm<T>({
  required BuildContext context,
  required String title,
  required Widget Function(BuildContext routeContext) formBuilder,
  required String submitLabel,
  required FutureOr<T?> Function() onSubmit,
  String? cancelLabel,
  List<TextEditingController> controllers = const [],
}) {
  final cancel =
      cancelLabel ?? MaterialLocalizations.of(context).cancelButtonLabel;
  Widget form(BuildContext routeContext) =>
      _FormScope(controllers: controllers, child: formBuilder(routeContext));
  var submitted = false;
  Future<void> submit(BuildContext routeContext) async {
    if (submitted) return;
    final value = await onSubmit();
    if (value == null || !routeContext.mounted) return;
    submitted = true;
    Navigator.of(routeContext).pop(value);
  }

  if (!useInputSheet(context)) {
    return showDialog<T>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: form(dialogContext)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(cancel),
          ),
          FilledButton(
            onPressed: () => submit(dialogContext),
            child: Text(submitLabel),
          ),
        ],
      ),
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final keyboard = MediaQuery.viewInsetsOf(sheetContext).bottom;
      final safeBottom = MediaQuery.viewPaddingOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: keyboard > 0 ? keyboard : safeBottom),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Theme.of(sheetContext).textTheme.titleLarge),
              const SizedBox(height: 18),
              form(sheetContext),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      child: Text(cancel),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => submit(sheetContext),
                      child: Text(submitLabel),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Releases the text controllers of a form once that form leaves the tree.
class _FormScope extends StatefulWidget {
  const _FormScope({required this.controllers, required this.child});

  final List<TextEditingController> controllers;
  final Widget child;

  @override
  State<_FormScope> createState() => _FormScopeState();
}

class _FormScopeState extends State<_FormScope> {
  // Fields are unmounted before their parent, so no field is left holding a
  // controller that is already gone.
  @override
  void dispose() {
    for (final controller in widget.controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
