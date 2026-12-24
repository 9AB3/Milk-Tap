import AppIntents
import SwiftUI
import WidgetKit

@available(iOS 18.0, *)
struct StartLeftControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        feedControl(.left, icon: "arrow.left.circle.fill")
            .displayName("Start Left")
            .description("Start a feed on the left with Milk Tap.")
    }
}

@available(iOS 18.0, *)
struct StartRightControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        feedControl(.right, icon: "arrow.right.circle.fill")
            .displayName("Start Right")
            .description("Start a feed on the right with Milk Tap.")
    }
}

@available(iOS 18.0, *)
struct SwitchControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        feedControl(.change, icon: "arrow.triangle.2.circlepath")
            .displayName("Switch Side")
            .description("Continue the current Milk Tap feed on the other side.")
    }
}

@available(iOS 18.0, *)
struct StopControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        feedControl(.stop, icon: "stop.fill")
            .displayName("Stop Feed")
            .description("Finish the current feed and save it to Milk Tap.")
    }
}

@available(iOS 18.0, *)
private struct ControlProvider: ControlValueProvider {
    let command: FeedCommand

    var previewValue: FeedSurface {
        var state = TrackerState()
        if !command.startsFeed { try? state.apply(.start(.left)) }
        return FeedSurface(controlsFor: state)
    }

    func currentValue() async throws -> FeedSurface {
        try FeedSurface(controlsFor: SharedTracker.open().read())
    }
}

@MainActor
@available(iOS 18.0, *)
private func feedControl(_ command: FeedCommand, icon: String) -> some ControlWidgetConfiguration {
    StaticControlConfiguration(
        kind: "com.spectatore.MilkTap.control." + command.rawValue,
        provider: ControlProvider(command: command)
    ) { current in
        ControlWidgetButton(action: current.intent(command)) {
            Label(command.controlLabel(current), systemImage: icon)
        }
        .disabled(!current.allows(command))
        .privacySensitive(!command.startsFeed && current.running && current.side != nil)
    }
}

private extension FeedCommand {
    func controlLabel(_ current: FeedSurface) -> String {
        guard current.available, current.lab == SharedTracker.isCloudLab else { return "Open Milk Tap" }
        switch self {
        case .left: return "Start Left"
        case .right: return "Start Right"
        case .change:
            guard current.running, let side = current.side else { return "Switch Side" }
            return side == .left ? "Switch to Right" : "Switch to Left"
        case .pause: return "Pause Feed"
        case .resume: return "Resume Feed"
        case .stop: return "Stop Feed"
        }
    }
}
