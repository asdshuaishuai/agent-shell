import ActivityKit
import Foundation

struct ApprovalActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var sessionName: String
    var title: String
    var toolName: String
    var detail: String
    var pendingCount: Int
  }
}
