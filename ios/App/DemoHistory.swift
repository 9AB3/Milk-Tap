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

    /// Only for screenshots and UI tests with disposable local stores.
    static func populate(_ store: TrackerStore) throws {
        let now = Date()
        try store.update { state in
            guard state == TrackerState() else { return }
            // Exercise the longer hour-and-minute text in every widget size.
            let recent = scene == "widgets" ? 107 : 35
            for (minutesAgo, first, second) in [(recent, 8, 7), (258, 12, 0), (433, 9, 6), (604, 8, 0)] {
                let start = now.addingTimeInterval(Double(-minutesAgo * 60))
                let boundary = start.addingTimeInterval(Double(first * 60))
                var segments = [Segment(side: second > 0 ? .left : .right, start: start, end: boundary)]
                if second > 0 {
                    segments.append(Segment(side: .right, start: boundary,
                                            end: boundary.addingTimeInterval(Double(second * 60))))
                }
                try state.apply(.save(Feed(segments: segments)))
            }
            if ProcessInfo.processInfo.environment["MILK_TAP_TRENDS_UI_TEST"] == "1" {
                // Always give the navigation test two adjacent editable days
                // in the previous reporting month, including on 1 January.
                let index = FeedingStatistics(state: state)
                let month = index.monthStart(containing: index.dayStart(containing: now))
                var start = index.dayStart(containing: month)
                for _ in 0..<2 {
                    let time = start.addingTimeInterval(3600)
                    let segment = Segment(side: .left, start: time, end: time.addingTimeInterval(900))
                    try state.apply(.save(Feed(segments: [segment])))
                    start = index.dayStart(containing: start.addingTimeInterval(-1))
                }
            } else if ["home", "active", "trends", "widgets", "breakdown"].contains(scene ?? "") {
                let calendar = Calendar(identifier: .gregorian)
                let today = FeedingStatistics(state: state).dayStart(containing: now)
                for offset in 1...65 where offset != 10 {
                    guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
                    // Leave room for the recent overnight examples in the
                    // previous day and keep its heading visible in the capture.
                    let count = offset == 1 ? 5 : [6, 8, 7, 9, 5, 7, 6, 8, 5, 8, 9, 7, 8][offset % 13]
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
        .background(LinearGradient(colors: [Color.milkPurple.opacity(0.5), Color.milkBerry.opacity(0.35)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
            .background(Color.milkBackground).ignoresSafeArea())
    }

    private func widget(_ family: WidgetFamily, width: CGFloat, height: CGFloat, active: Bool) -> some View {
        var state = model.state
        if active { try? state.apply(.start(.left), now: now.addingTimeInterval(-321)) }
        let surface = FeedSurface(state, now: now, family: family)
        return HomeFeedContent(surface: surface, date: now, family: family)
            .frame(width: width, height: height)
            .background(Color.milkBackground, in: RoundedRectangle(cornerRadius: 24))
    }
}
#endif
