import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct FeedingActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FeedAttributes.self) { context in
            if context.attributes.lab == SharedTracker.isCloudLab {
                FeedingCard(state: context.state)
                    .activityBackgroundTint(FeedPalette.surface)
                    .activitySystemActionForegroundColor(FeedPalette.ink)
            } else {
                Label("Open Milk Tap", systemImage: "drop.fill")
            }
        } dynamicIsland: { context in
            // An installed build can replace the one that started this activity.
            // Never render its side, times or controls in the other environment.
            guard context.attributes.lab == SharedTracker.isCloudLab else {
                return DynamicIsland {
                    DynamicIslandExpandedRegion(.center) { Text("Open Milk Tap") }
                } compactLeading: {
                    Image(systemName: "drop.fill")
                } compactTrailing: {
                    EmptyView()
                } minimal: {
                    Image(systemName: "drop.fill")
                }
            }
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    SideLabel(state: state)
                        .foregroundStyle(.white)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    TotalClock(state: state)
                        .frame(width: 124)
                        .foregroundStyle(.white)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 9) {
                        SideTotals(state: state)
                        FeedActions(state: state)
                    }
                    .foregroundStyle(.white)
                    .environment(\.colorScheme, .dark)
                    .padding(.top, 4)
                }
            } compactLeading: {
                SideMark(side: state.side)
            } compactTrailing: {
                LiveClock(start: state.start)
                    .font(.caption.bold())
                    .minimumScaleFactor(0.7)
                    .frame(width: 54)
                    .multilineTextAlignment(.trailing)
                    .privacySensitive()
            } minimal: {
                SideMark(side: state.side)
            }
            .keylineTint(FeedPalette.sage)
        }
    }
}

private typealias LiveState = FeedAttributes.ContentState

private struct FeedingCard: View {
    let state: LiveState

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                SideLabel(state: state)
                    .layoutPriority(1)
                TotalClock(state: state)
            }
            SideTotals(state: state)
            FeedActions(state: state)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .foregroundStyle(FeedPalette.ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct SideLabel: View {
    let state: LiveState

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("Milk Tap", systemImage: "drop.fill")
                .font(.caption.weight(.medium))
            Text(state.side == .left ? "Feeding left" : "Feeding right")
                .font(.headline)
                .privacySensitive()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .accessibilityElement(children: .combine)
    }
}

private struct SideMark: View {
    let side: Side

    var body: some View {
        Text(side == .left ? "L" : "R")
            .font(.system(.caption, design: .rounded, weight: .heavy))
            .frame(width: 20, height: 20)
            .background(side == .left ? FeedPalette.sage : FeedPalette.rose, in: Circle())
            .foregroundStyle(FeedPalette.surface)
            .accessibilityLabel(side == .left ? "Feeding on the left" : "Feeding on the right")
            .privacySensitive()
    }
}

private struct TotalClock: View {
    let state: LiveState

    var body: some View {
        LiveClock(start: state.start)
            .font(.system(.largeTitle, design: .rounded, weight: .semibold))
            .minimumScaleFactor(0.65)
            .multilineTextAlignment(.trailing)
            .accessibilityLabel("Total feeding time")
            .accessibilityValue(Text(state.start, style: .timer))
            .privacySensitive()
    }
}

private struct FeedActions: View {
    let state: LiveState

    var body: some View {
        HStack(spacing: 10) {
            button(.change, icon: "arrow.triangle.2.circlepath", tint: FeedPalette.sage)
            button(.stop, icon: "stop.fill", tint: FeedPalette.rose)
        }
    }

    private func button(_ command: FeedCommand, icon: String, tint: Color) -> some View {
        Button(intent: FeedIntent(command, revision: state.revision, fromActivity: true)) {
            Label(command.buttonTitle, systemImage: icon)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(FeedPalette.surface)
                .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.spokenLabel)
    }
}
