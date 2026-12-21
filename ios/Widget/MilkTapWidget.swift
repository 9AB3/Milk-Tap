import AppIntents
import SwiftUI
import WidgetKit

private struct FeedEntry: TimelineEntry {
    struct Running {
        let side: Side
        let start: Date
        let revision: UUID
    }

    let date: Date
    let available: Bool
    var active: Running?
    var last: Side?
    var ended: Date?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> FeedEntry {
        FeedEntry(date: .now, available: true)
    }

    private func snapshot() -> FeedEntry {
        guard let state = try? SharedTracker.open().read() else {
            return FeedEntry(date: .now, available: false)
        }
        var entry = FeedEntry(date: .now, available: true)
        if let active = state.active {
            entry.active = .init(side: active.side, start: active.start, revision: active.revision)
        } else if state.settings.showLastOnWidget, let feed = state.feeds.first {
            entry.last = feed.lastSide
            entry.ended = feed.end
        }
        return entry
    }

    func getSnapshot(in context: Context, completion: @escaping (FeedEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : snapshot())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FeedEntry>) -> Void) {
        let entry = snapshot()
        // Buttons and app writes request immediate reloads. This is a recovery path.
        completion(Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(1800))))
    }
}

private struct TrackerFace: View {
    let entry: FeedEntry

    private func button(_ title: LocalizedStringKey, label: String, action: FeedCommand) -> some View {
        Button(intent: FeedIntent(action, revision: entry.active?.revision)) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.primary.opacity(0.18), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    var body: some View {
        VStack(spacing: 2) {
            if !entry.available {
                Label("Open Milk Tap", systemImage: "lock")
            } else if let active = entry.active {
                HStack {
                    Text(active.side == .left ? "Left" : "Right")
                    Text(active.start, style: .timer).monospacedDigit().multilineTextAlignment(.trailing)
                }
                .privacySensitive().accessibilityElement(children: .combine)
                HStack(spacing: 5) {
                    button("Switch", label: "Switch feeding side", action: .change)
                    button("Stop", label: "Stop and save feed", action: .stop)
                }
            } else {
                if let side = entry.last, let date = entry.ended {
                    HStack {
                        Text(side == .left ? "Last left" : "Last right")
                        Text(date, style: .relative).multilineTextAlignment(.trailing)
                    }
                    .privacySensitive().accessibilityElement(children: .combine)
                } else {
                    Label("Milk Tap", systemImage: "drop.fill")
                }
                HStack(spacing: 5) {
                    button("Left", label: "Start feeding on the left", action: .left)
                    button("Right", label: "Start feeding on the right", action: .right)
                }
            }
        }
        .font(.caption.weight(.medium))
        .lineLimit(1).minimumScaleFactor(0.75)
        .padding(.vertical, 1)
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }
}

@main
struct MilkTapWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SharedTracker.widgetKind, provider: Provider()) { entry in
            TrackerFace(entry: entry)
        }
        .configurationDisplayName("Milk Tap")
        .description("Start, switch and stop a feed. Unlock when prompted.")
        .supportedFamilies([.accessoryRectangular])
        .contentMarginsDisabled()
    }
}
