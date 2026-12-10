import 'package:flutter/services.dart';

/// Bridges ACP permission requests to an iOS Live Activity / Dynamic Island.
///
/// The app only presents agent state; it never runs the agent or the model.
class LiveActivityService {
  static const _channel = MethodChannel('agent_shell/live_activity');
  static Future<void> _tail = Future<void>.value();

  /// Serializes show/clear so a late "show" cannot recreate a stale activity
  /// after the user has already resolved the request.
  ///
  /// Returns the error-swallowed tail, so callers that `unawaited` the result
  /// never surface an unhandled async error.
  static Future<void> _enqueue(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.catchError((Object _) {});
    return _tail;
  }

  static Future<void> showApproval({
    required String session,
    required String title,
    required String tool,
    required String detail,
    required int count,
  }) {
    return _enqueue(() async {
      try {
        await _channel.invokeMethod<bool>('showApproval', {
          'session': session,
          'title': title,
          'tool': tool,
          'detail': detail,
          'count': count,
        });
      } on MissingPluginException {
        // Android, desktop and test environments have no ActivityKit bridge.
      } on PlatformException {
        // Live Activities may be disabled by the user or unavailable on
        // iOS < 16.1.
      }
    });
  }

  static Future<void> clearApproval() {
    return _enqueue(() async {
      try {
        await _channel.invokeMethod<void>('clearApproval');
      } on MissingPluginException {
        // No native bridge on this platform.
      } on PlatformException {
        // Nothing to clear.
      }
    });
  }
}
