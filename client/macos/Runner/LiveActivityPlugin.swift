import FlutterMacOS
import Foundation

/// macOS has no Live Activity / Dynamic Island.
///
/// The Dart side asks for an approval banner on every permission request.
/// Without a handler each call would surface as `MissingPluginException` on
/// the platform channel; answering here keeps the channel quiet and lets the
/// Dart code treat "not shown" as an ordinary result.
final class LiveActivityPlugin: NSObject, FlutterPlugin {
  static let channelName = "agent_shell/live_activity"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger
    )
    registrar.addMethodCallDelegate(LiveActivityPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    switch call.method {
    case "showApproval":
      // False means "could not show", the same value iOS returns when the
      // user has disabled Live Activities.
      result(false)
    case "clearApproval":
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
