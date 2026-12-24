import AppIntents
import SwiftUI
import WidgetKit

@main
struct MilkTapWidgets: WidgetBundle {
    var body: some Widget {
        MilkTapWidget()
        LeftPanel()
        RightPanel()
        FeedingActivityWidget()
        if #available(iOS 18.0, *) {
            StartLeftControl()
            StartRightControl()
            SwitchControl()
            StopControl()
        }
    }
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> FeedEntry {
        // The gallery never reads the App Group. Use a throwaway example
        // whose revision cannot match the real tracker.
        let now = Date()
        let start = now.addingTimeInterval(-7200)
        var preview = TrackerState()
        try? preview.apply(.save(Feed(segments: [
            Segment(side: .left, start: start, end: start.addingTimeInterval(600)),
            Segment(side: .right, start: start.addingTimeInterval(600), end: start.addingTimeInterval(1500))
        ])), now: now)
        return FeedEntry(date: now, surface: FeedSurface(preview, now: now, family: context.family))
    }

    func getSnapshot(in context: Context, completion: @escaping (FeedEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        let now = Date()
        let surface = try? FeedSurface(SharedTracker.open().read(), now: now, family: context.family)
        completion(FeedEntry(date: now, surface: surface))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FeedEntry>) -> Void) {
        let now = Date()
        let entries = FeedEntry.timeline(from: now, family: context.family) {
            try SharedTracker.open().read()
        }
        // Keep the earlier safety refresh for delayed delivery. The system can
        // show the known count changes even when this reload is deferred.
        var refresh = now.addingTimeInterval(1800)
        if entries.count == FeedEntry.limit, let last = entries.last { refresh = min(refresh, last.date) }
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }
}

struct MilkTapWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedTracker.widgetKind, provider: Provider()) {
            MainFeedFace(entry: $0)
        }
        .configurationDisplayName("Milk Tap — Compact")
        .description("See time since the last start. Start, switch and stop on the Home or Lock Screen.")
        .supportedFamilies([.accessoryRectangular, .systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct MainFeedFace: View {
    @Environment(\.widgetFamily) private var family
    let entry: FeedEntry

    var body: some View {
        if family == .accessoryRectangular {
            TrackerFace(entry: entry, panel: .compact)
        } else {
            HomeFeedWidget(surface: entry.surface, date: entry.date, family: family)
        }
    }
}

private struct LeftPanel: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedTracker.leftPanelKind, provider: Provider()) {
            TrackerFace(entry: $0, panel: .left)
        }
        .configurationDisplayName("Milk Tap — Left Panel")
        .description("Start left or switch sides. Place beside the Right Panel.")
        .supportedFamilies([.accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct RightPanel: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedTracker.rightPanelKind, provider: Provider()) {
            TrackerFace(entry: $0, panel: .right)
        }
        .configurationDisplayName("Milk Tap — Right Panel")
        .description("See time from the first start. Start right or stop a feed.")
        .supportedFamilies([.accessoryRectangular])
        .contentMarginsDisabled()
    }
}

private struct TrackerFace: View {
    enum Panel { case compact, left, right }

    let entry: FeedEntry
    let panel: Panel

    var body: some View {
        VStack(spacing: 2) {
            if let surface = entry.surface, surface.available, surface.lab == SharedTracker.isCloudLab {
                heading(surface)
                    .font(panel == .compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .padding(.horizontal, 4)
                    .privacySensitive(surface.side != nil)
                    .accessibilityElement(children: .combine)
                HStack(spacing: 4) {
                    if panel != .right { button(surface.leftButton, surface) }
                    if panel != .left { button(surface.rightButton, surface) }
                }
            } else {
                Label("Open Milk Tap", systemImage: "lock")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .padding(1)
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    @ViewBuilder
    private func heading(_ surface: FeedSurface) -> some View {
        if let side = surface.side, let start = surface.start {
            let title = side == .left ? "Left" : "Right"
            if surface.running {
                HStack(spacing: 4) {
                    if panel != .right {
                        Text(surface.paused ? "Paused · \(title)" : (panel == .left ? "Feeding \(title)" : title))
                            .fontWeight(.heavy)
                            .layoutPriority(1)
                    }
                    if panel != .left {
                        LiveClock(start: surface.current?.clockStart ?? start, pausedAt: surface.current?.pausedAt)
                            .multilineTextAlignment(panel == .right ? .center : .trailing)
                            .accessibilityLabel("Total feeding time")
                    }
                }
            } else {
                HStack(spacing: 3) {
                    if panel != .right {
                        Text("Last: \(Text(title).bold())")
                    }
                    if panel == .compact { Text("·").accessibilityHidden(true) }
                    if panel != .left {
                        Group {
                            if start > entry.date {
                                Text("Just now")
                            } else {
                                Text("\(Text(start, style: .relative)) ago")
                            }
                        }
                        .accessibilityLabel("Time since the last feed started")
                        .accessibilityValue(Text(start, style: .relative))
                        if panel == .right, let due = surface.reminder, due > entry.date {
                            HStack(spacing: 2) {
                                Image(systemName: "bell.fill").accessibilityHidden(true)
                                Text(due, style: .time)
                            }
                            .font(.caption2.weight(.medium))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Next reminder")
                            .accessibilityValue(Text(due, style: .time))
                        }
                    }
                }
            }
        } else {
            Text(surface.running ? "Feeding" : "Milk Tap")
        }
    }

    private func button(_ command: FeedCommand, _ surface: FeedSurface) -> some View {
        Button(intent: surface.intent(command)) {
            Text(command.buttonTitle)
                .font(panel == .compact ? .subheadline.bold() : .headline.bold())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.primary.opacity(0.21), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.spokenLabel)
    }
}
