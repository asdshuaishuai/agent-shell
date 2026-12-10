import ActivityKit
import Flutter
import Foundation
import UIKit

final class LiveActivityPlugin: NSObject, FlutterPlugin {
  static let channelName = "agent_shell/live_activity"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(LiveActivityPlugin(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "showApproval":
      guard #available(iOS 16.1, *) else {
        result(false)
        return
      }
      guard let args = call.arguments as? [String: Any] else {
        result(false)
        return
      }
      let state = ApprovalActivityAttributes.ContentState(
        sessionName: args["session"] as? String ?? "Agent Shell",
        title: args["title"] as? String ?? "Approval needed",
        toolName: args["tool"] as? String ?? "Tool",
        detail: args["detail"] as? String ?? "",
        pendingCount: args["count"] as? Int ?? 1
      )
      Task { @MainActor in
        let shown = await LiveActivityController.shared.show(state)
        result(shown)
      }
    case "clearApproval":
      guard #available(iOS 16.1, *) else {
        result(nil)
        return
      }
      Task { @MainActor in
        await LiveActivityController.shared.clear()
        result(nil)
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

@available(iOS 16.1, *)
@MainActor
private final class LiveActivityController {
  static let shared = LiveActivityController()

  func show(_ state: ApprovalActivityAttributes.ContentState) async -> Bool {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }

    let activities = Activity<ApprovalActivityAttributes>.activities
    if let current = activities.first {
      for duplicate in activities.dropFirst() {
        await end(duplicate)
      }
      if #available(iOS 16.2, *) {
        await current.update(
          ActivityContent(state: state, staleDate: Date().addingTimeInterval(1800))
        )
      } else {
        await current.update(using: state)
      }
      return true
    }

    do {
      if #available(iOS 16.2, *) {
        _ = try Activity.request(
          attributes: ApprovalActivityAttributes(),
          content: ActivityContent(
            state: state,
            staleDate: Date().addingTimeInterval(1800)
          ),
          pushType: nil
        )
      } else {
        _ = try Activity.request(
          attributes: ApprovalActivityAttributes(),
          contentState: state,
          pushType: nil
        )
      }
      return true
    } catch {
      return false
    }
  }

  func clear() async {
    for activity in Activity<ApprovalActivityAttributes>.activities {
      await end(activity)
    }
  }

  private func end(_ activity: Activity<ApprovalActivityAttributes>) async {
    if #available(iOS 16.2, *) {
      await activity.end(nil, dismissalPolicy: .immediate)
    } else {
      await activity.end(dismissalPolicy: .immediate)
    }
  }
}
