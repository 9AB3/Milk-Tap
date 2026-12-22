#if DEBUG && targetEnvironment(simulator)
import SwiftUI

enum DemoHistory {
    static var scene: String? {
        let env = ProcessInfo.processInfo.environment
        guard env["MILK_TAP_SCREENSHOTS"] == "1",
              let run = env["MILK_TAP_UI_TEST"], UUID(uuidString: run) != nil else { return nil }
        return env["MILK_TAP_SCREEN"]
    }

    /// Used only by the screenshot job with a new temporary UI test container.
    static func populate(_ store: TrackerStore) throws {
        let now = Date()
        try store.update { state in
            guard state == TrackerState() else { return }
            for (minutesAgo, first, second) in [(107, 8, 7), (258, 12, 0), (433, 9, 6), (604, 8, 0)] {
                let start = now.addingTimeInterval(Double(-minutesAgo * 60))
                let boundary = start.addingTimeInterval(Double(first * 60))
                var segments = [Segment(side: second > 0 ? .left : .right, start: start, end: boundary)]
                if second > 0 {
                    segments.append(Segment(side: .right, start: boundary,
                                            end: boundary.addingTimeInterval(Double(second * 60))))
                }
                try state.apply(.save(Feed(segments: segments)))
            }
            if scene == "active" {
                try state.apply(.start(.left), now: now.addingTimeInterval(-942))
                if let timer = state.active {
                    try state.apply(.switchSide(timer.revision), now: now.addingTimeInterval(-342))
                }
            }
        }
    }
}

/// Simulator-only visual checks use the real screens with a temporary store.
struct DemoScreen: View {
    @ObservedObject var model: TrackerModel
    let scene: String

    var body: some View {
        switch scene {
        case "settings": NavigationStack { SettingsView(model: model) }
        case "partner":
            NavigationStack {
                Form {
                    PartnerSection(model: model)
                    Section("iCloud and data") { CloudDataRows(model: model) }
                }
                .scrollContentBackground(.hidden)
                .background(Color.milkBackground)
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
            }
        case "samples":
            if let samples = model.samples {
                NavigationStack { SampleSharingView(model: samples, cloud: samples.cloud) }
            }
        case "privacy": NavigationStack { PrivacyNotice() }
        case "guide": NavigationStack { WidgetGuide() }
        case "controls": NavigationStack { ControlGuide() }
        case "export": NavigationStack { ArchiveTransfer(model: model, mode: .export) }
        case "restore": NavigationStack { ArchiveTransfer(model: model, mode: .restore) }
        case "editor": FeedEditor(original: model.state.feeds.first, feeds: model.state.feeds) { _ in nil }
        default: HomeView(model: model)
        }
    }
}
#endif
