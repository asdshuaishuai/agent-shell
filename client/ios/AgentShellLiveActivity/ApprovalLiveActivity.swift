import ActivityKit
import SwiftUI
import WidgetKit

@main
struct AgentShellLiveActivityBundle: WidgetBundle {
  var body: some Widget {
    ApprovalLiveActivity()
  }
}

struct ApprovalLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: ApprovalActivityAttributes.self) { context in
      ApprovalLockScreenView(state: context.state)
        .activityBackgroundTint(Color(red: 0.05, green: 0.07, blue: 0.10))
        .activitySystemActionForegroundColor(.orange)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Image(systemName: "shield.lefthalf.filled")
            .font(.title3)
            .foregroundStyle(.orange)
            .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Text("\(context.state.pendingCount)")
            .font(.system(.title3, design: .rounded).weight(.bold))
            .foregroundStyle(.orange)
            .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.center) {
          VStack(alignment: .leading, spacing: 2) {
            Text(context.state.title)
              .font(.caption2)
              .foregroundStyle(.secondary)
              .lineLimit(1)
            Text(context.state.toolName)
              .font(.subheadline.weight(.semibold))
              .lineLimit(1)
          }
        }
        DynamicIslandExpandedRegion(.bottom) {
          HStack(spacing: 6) {
            Image(systemName: "hand.tap.fill")
              .font(.caption2)
            Text(context.state.detail)
              .font(.caption2)
              .lineLimit(1)
          }
          .foregroundStyle(.secondary)
        }
      } compactLeading: {
        Image(systemName: "shield.lefthalf.filled")
          .foregroundStyle(.orange)
      } compactTrailing: {
        Text("\(context.state.pendingCount)")
          .font(.caption2.weight(.bold))
          .foregroundStyle(.orange)
      } minimal: {
        Image(systemName: "shield.lefthalf.filled")
          .foregroundStyle(.orange)
      }
      .keylineTint(.orange)
    }
  }
}

private struct ApprovalLockScreenView: View {
  let state: ApprovalActivityAttributes.ContentState

  var body: some View {
    HStack(spacing: 12) {
      ZStack {
        Circle()
          .fill(Color.orange.opacity(0.16))
        Image(systemName: "shield.lefthalf.filled")
          .font(.title3)
          .foregroundStyle(.orange)
      }
      .frame(width: 42, height: 42)

      VStack(alignment: .leading, spacing: 3) {
        Text(state.title)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .lineLimit(1)
        Text(state.toolName)
          .font(.headline)
          .lineLimit(1)
        Text(state.detail)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      Spacer(minLength: 6)

      VStack(spacing: 1) {
        Text("\(state.pendingCount)")
          .font(.system(.title2, design: .rounded).weight(.bold))
          .foregroundStyle(.orange)
        Text(state.sessionName)
          .font(.caption2)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(14)
  }
}
