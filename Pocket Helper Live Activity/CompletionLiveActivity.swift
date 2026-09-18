import ActivityKit
import SwiftUI
import WidgetKit

struct CompletionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CompletionActivityAttributes.self) { context in
            HStack(spacing: 14) {
                completionSymbol(failedCount: context.state.failedCount)
                    .font(.title2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.state.failedCount == 0 ? "Compression Complete" : "Conversion Finished")
                        .font(.headline)
                    Text(summary(for: context.state))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding()
            .activityBackgroundTint(Color(.secondarySystemBackground))
            .activitySystemActionForegroundColor(.primary)
            .widgetURL(URL(string: "pockethelper://completion"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    completionSymbol(failedCount: context.state.failedCount)
                        .font(.title2)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.state.failedCount == 0 ? "Compression Complete" : "Conversion Finished")
                            .font(.headline)
                        Text(summary(for: context.state))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                completionSymbol(failedCount: context.state.failedCount)
            } compactTrailing: {
                Text("\(context.state.completedCount)")
                    .font(.caption.monospacedDigit())
            } minimal: {
                completionSymbol(failedCount: context.state.failedCount)
            }
            .widgetURL(URL(string: "pockethelper://completion"))
            .keylineTint(context.state.failedCount == 0 ? .green : .orange)
        }
    }

    @ViewBuilder
    private func completionSymbol(failedCount: Int) -> some View {
        Image(systemName: failedCount == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            .foregroundStyle(failedCount == 0 ? .green : .orange)
            .accessibilityLabel(failedCount == 0 ? "Complete" : "Some items failed")
    }

    private func summary(for state: CompletionActivityAttributes.ContentState) -> String {
        if state.failedCount > 0 {
            return String(localized: "\(state.completedCount) completed, \(state.failedCount) failed")
        }
        return String(localized: "\(state.completedCount) items saved")
    }
}
