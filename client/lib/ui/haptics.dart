import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Small, platform-safe haptics used by taps that change something.
///
/// On platforms without a haptic engine the channel call is a no-op, so
/// callers never need to branch.
class Haptics {
  const Haptics._();

  /// Light tap for selection and ordinary buttons.
  static Future<void> tap() => _run(HapticFeedback.lightImpact);

  /// Confirmation for a completed action (added, sent, approved).
  static Future<void> success() => _run(HapticFeedback.mediumImpact);

  /// Warning before a destructive action.
  static Future<void> warn() => _run(HapticFeedback.heavyImpact);

  static Future<void> _run(Future<void> Function() action) async {
    if (kIsWeb) return;
    try {
      await action();
    } on Object {
      // Missing platform implementation: haptics are best effort.
    }
  }
}
