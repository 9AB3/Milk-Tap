import ActivityKit
import SwiftUI
import WidgetKit

struct SampleActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SampleAttributes.self) { context in
            SampleCard(current: context.state)
                .foregroundStyle(FeedPalette.ink)
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
                .activityBackgroundTint(FeedPalette.surface)
                .activitySystemActionForegroundColor(FeedPalette.ink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    SampleCard(current: context.state)
                        .foregroundStyle(.white)
                }
            } compactLeading: {
                Text("SAMPLE").font(.caption2.bold())
            } compactTrailing: {
                LiveClock(start: context.state.start)
                    .font(.caption.bold())
                    .minimumScaleFactor(0.7)
                    .frame(width: 54)
                    .privacySensitive()
            } minimal: {
                Text("SAMPLE")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityLabel("Milk Tap sample")
            }
        }
    }
}

private struct SampleCard: View {
    let current: SampleAttributes.ContentState

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SAMPLE").font(.caption.bold())
                    Text(current.side == .left ? "Sample left" : "Sample right")
                        .font(.headline)
                        .privacySensitive()
                }
                .layoutPriority(1)
                LiveClock(start: current.start)
                    .multilineTextAlignment(.trailing)
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .privacySensitive()
            }
            HStack(spacing: 12) {
                ForEach(Side.allCases, id: \.self) { side in
                    HStack(spacing: 5) {
                        Text(side == .left ? "Left" : "Right").layoutPriority(1)
                        if side == current.side {
                            LiveClock(start: current.sideStart)
                        } else {
                            Text(Duration.seconds(current.otherSeconds).formatted(.time(pattern: .minuteSecond)))
                                .monospacedDigit()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.subheadline)
            .privacySensitive()
            HStack(spacing: 10) {
                SampleButton(command: .change, step: current.step, activity: true)
                SampleButton(command: .stop, step: current.step, activity: true)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
    }
}
