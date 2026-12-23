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

enum FeedPalette {
    static let surface = adaptive(0xFAF7EF, 0x151A17)
    static let ink = adaptive(0x22392F, 0xF3EEE3)
    static let sage = adaptive(0x426851, 0xA0C8AD)
    static let rose = adaptive(0x985463, 0xE6AFB7)

    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let value = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((value >> 16) & 255) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255,
                alpha: 1
            )
        })
    }
}
#endif
