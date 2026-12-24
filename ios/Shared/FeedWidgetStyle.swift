#if !MILKTAP_APP || (DEBUG && targetEnvironment(simulator))
import SwiftUI

extension FeedCommand {
    var icon: String {
        switch self {
        case .change: "arrow.triangle.2.circlepath"
        case .pause: "pause.fill"
        case .resume: "play.fill"
        case .stop: "stop.fill"
        case .left: "arrow.left"
        case .right: "arrow.right"
        }
    }

    var buttonTitle: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .change: "Switch"
        case .pause: "Pause"
        case .resume: "Resume"
        case .stop: "Stop"
        }
    }

    var spokenLabel: String {
        switch self {
        case .left: "Start feeding on the left"
        case .right: "Start feeding on the right"
        case .change: "Switch feeding side"
        case .pause: "Pause feed"
        case .resume: "Resume feed"
        case .stop: "Stop and save feed"
        }
    }
}

/// WidgetKit advances this timer without waking the app. The closed interval
/// holds the display at zero if another phone's start lies in the future.
struct LiveClock: View {
    let start: Date
    var pausedAt: Date? = nil

    var body: some View {
        Text(timerInterval: start...max(start, Date.distantFuture), pauseTime: pausedAt, countsDown: false)
            .monospacedDigit()
            .lineLimit(1)
    }
}

struct SideTotals: View {
    let state: FeedAttributes.ContentState

    var body: some View {
        HStack(spacing: 16) {
            total(on: .left)
            total(on: .right)
        }
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .privacySensitive()
    }

    private func total(on side: Side) -> some View {
        HStack(spacing: 5) {
            Text(side == .left ? "Left" : "Right")
                .fontWeight(side == state.side ? .bold : .regular)
                .layoutPriority(1)
            if state.side == side {
                LiveClock(start: state.sideTimerStart, pausedAt: state.pausedAt)
            } else {
                Text(Duration.seconds(state.otherSideSeconds).formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
#endif
