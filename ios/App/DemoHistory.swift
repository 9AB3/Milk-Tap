#if DEBUG && targetEnvironment(simulator)
import SwiftUI
import WidgetKit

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
            // Isolated and never synced. Populate whole prior days so screenshots
            // and navigation tests exercise the actual monthly calculation.
            if ["trends", "widgets", "breakdown"].contains(scene ?? "") ||
                ProcessInfo.processInfo.environment["MILK_TAP_TRENDS_UI_TEST"] == "1" {
                let calendar = Calendar(identifier: .gregorian)
                let today = FeedingStatistics(state: state).dayStart(containing: now)
                for offset in 1...65 where offset != 10 || scene == nil {
                    guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
                    let count = [6, 8, 7, 9, 5, 7, 6, 8, 5, 8, 9, 7, 8][offset % 13]
                    for number in 0..<count {
                        let start = day.addingTimeInterval(Double(900 + number * 5100))
                        let side: Side = number.isMultiple(of: 2) ? .left : .right
                        let end = start.addingTimeInterval(Double(600 + (number % 5) * 120))
                        try state.apply(.save(Feed(segments: [Segment(side: side, start: start, end: end)])))
                    }
                }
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
        case "trends", "breakdown": NavigationStack { FeedingTrends(model: model, edit: { _ in }) }
        case "widgets": DemoWidgets(model: model)
        default: HomeView(model: model, route: .constant(nil))
        }
    }
}

/// Actual widget layouts inside the app, with inert action labels. No
/// Simulator gallery data or App Group history is touched.
private struct DemoWidgets: View {
    @ObservedObject var model: TrackerModel
    private let now = Date()

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 22) {
                widget(.systemSmall, width: 158, height: 158, active: false)
                widget(.systemSmall, width: 158, height: 158, active: true)
            }
            widget(.systemMedium, width: 338, height: 158, active: false)
            widget(.systemLarge, width: 338, height: 354, active: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [Color.milkSage.opacity(0.5), Color.milkRose.opacity(0.35)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
            .background(Color.milkBackground).ignoresSafeArea())
    }

    private func widget(_ family: WidgetFamily, width: CGFloat, height: CGFloat, active: Bool) -> some View {
        var state = model.state
        if active { try? state.apply(.start(.left), now: now.addingTimeInterval(-321)) }
        let surface = FeedSurface(state, now: now, family: family)
        return HomeFeedContent(surface: surface, date: now, family: family)
            .frame(width: width, height: height)
            .background(FeedPalette.surface, in: RoundedRectangle(cornerRadius: 24))
    }
}
#endif
