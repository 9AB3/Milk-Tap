import AppIntents
import SwiftUI
import WidgetKit

/// The compact Lock Screen widget and all Home Screen sizes share a kind,
/// timeline and actions. Timer text advances without reloading the timeline.
struct HomeFeedWidget: View {
    @Environment(\.widgetRenderingMode) private var mode
    let surface: FeedSurface?
    let date: Date
    let family: WidgetFamily
    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    var body: some View {
        Group {
            if let surface, surface.available, surface.lab == SharedTracker.isCloudLab {
                VStack(alignment: .leading, spacing: small ? 4 : 8) {
                    if large { brand(surface) }
                    details(surface)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .privacySensitive(surface.side != nil)
                    HStack(spacing: small ? 6 : 10) {
                        action(surface.leftButton, surface: surface, tint: FeedPalette.sage)
                        action(surface.rightButton, surface: surface, tint: FeedPalette.rose)
                    }
                }
            } else {
                Label("Open Milk Tap", systemImage: "lock.fill")
                    .font(.headline)
                    .accessibilityHint("Check sharing and widget privacy in Settings.")
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(FeedPalette.ink)
        .padding(.horizontal, small ? 11 : large ? 20 : 16)
        .padding(.vertical, small ? 10 : large ? 18 : 12)
        .containerBackground(for: .widget) { FeedPalette.surface }
    }

    private func brand(_ surface: FeedSurface) -> some View {
        HStack {
            Label("Milk Tap", systemImage: "drop.fill")
                .widgetAccentable()
            Spacer()
            if let due = surface.reminder, due > date {
                Label {
                    Text(due, style: .time)
                        .accessibilityLabel("Next reminder")
                        .accessibilityValue(Text(due, style: .time))
                } icon: {
                    Image(systemName: "bell.fill")
                }
                .privacySensitive()
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(FeedPalette.sage)
    }

    @ViewBuilder
    private func details(_ surface: FeedSurface) -> some View {
        if let side = surface.side {
            if small {
                VStack(alignment: .leading, spacing: 2) {
                    primary(surface, side: side)
                    if let last = surface.last {
                        if surface.running {
                            previous(last)
                        } else {
                            Text("Duration \(length(last.duration))")
                                .accessibilityLabel("Duration \(spoken(last.duration))")
                        }
                    }
                }
                .font(.caption)
            } else if large {
                VStack(alignment: .leading, spacing: 8) {
                    primary(surface, side: side)
                    if let current = surface.current {
                        SideTotals(state: current)
                    }
                    if let last = surface.last {
                        recap(last, previous: surface.running)
                            .padding(12)
                            .background(FeedPalette.sage.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            } else {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        primary(surface, side: side)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let last = surface.last {
                        Divider().frame(height: 42)
                        recap(last, previous: surface.running)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if !large {
                    Label("Milk Tap", systemImage: "drop.fill")
                        .font(.caption.bold())
                        .foregroundStyle(FeedPalette.sage)
                }
                Text("Ready to feed")
                    .font(.system(small ? .headline : .title2, design: .rounded, weight: .semibold))
            }
        }
    }

    @ViewBuilder
    private func primary(_ surface: FeedSurface, side: Side) -> some View {
        HStack(spacing: 5) {
            if !large {
                Image(systemName: "drop.fill")
                    .widgetAccentable()
                    .accessibilityHidden(true)
            }
            Text(surface.running ? "Feeding \(side.rawValue)" : "Last feed · \(name(side))")
        }
        .foregroundStyle(FeedPalette.sage)
        .font(small ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
        Group {
            if let current = surface.current {
                LiveClock(start: current.start)
                    .accessibilityLabel("Total feeding time")
                    .accessibilityValue(Text(current.start, style: .timer))
            } else if let last = surface.last {
                elapsed(last)
                    .accessibilityLabel("Time since the last feed started")
                    .accessibilityValue(elapsed(last))
            }
        }
        .font(.system(small ? .title2 : large ? .largeTitle : .title, design: .rounded, weight: .semibold))
        .monospacedDigit()
    }

    private func recap(_ last: FeedSurface.Completed, previous: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if previous {
                Text("Last feed · \(name(last.side))").fontWeight(.semibold)
                HStack(spacing: 4) {
                    Text(length(last.duration))
                        .accessibilityLabel("Duration \(spoken(last.duration))")
                    Text("·").accessibilityHidden(true)
                    elapsed(last)
                }
            } else {
                Text("Duration \(length(last.duration))")
                    .fontWeight(.semibold)
                    .accessibilityLabel("Duration \(spoken(last.duration))")
                Text("Started \(Text(last.start, style: .time))")
            }
            if large {
                HStack {
                    Text("Left \(length(last.left))")
                    Spacer()
                    Text("Right \(length(last.right))")
                }
                .foregroundStyle(FeedPalette.sage)
            }
        }
        .font(large ? .subheadline : .caption)
        .accessibilityElement(children: .combine)
    }

    private func previous(_ last: FeedSurface.Completed) -> some View {
        HStack(spacing: 3) {
            Text(last.side == .left ? "Last L" : "Last R")
            Text(length(last.duration))
            Text("·")
            elapsed(last)
        }
        .font(.caption2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last feed, \(name(last.side)). Duration \(spoken(last.duration))")
        .accessibilityValue(elapsed(last))
    }

    private func elapsed(_ last: FeedSurface.Completed) -> Text {
        last.start > date ? Text("Just now") : Text("\(Text(last.start, style: .relative)) ago")
    }

    private func length(_ seconds: TimeInterval) -> String {
        if seconds > 0 && seconds < 1 { return "<1s" }
        return Duration.seconds(Int(seconds)).formatted(.units(
            allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2
        ))
    }

    private func spoken(_ seconds: TimeInterval) -> String {
        if seconds > 0 && seconds < 1 { return "under one second" }
        return Duration.seconds(Int(seconds)).formatted(.units(
            allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2
        ))
    }

    private func name(_ side: Side) -> String { side == .left ? "Left" : "Right" }

    private func action(_ command: FeedCommand, surface: FeedSurface, tint: Color) -> some View {
        Button(intent: surface.intent(command)) {
            HStack(spacing: 6) {
                if !small && !command.startsFeed {
                    Image(systemName: command == .change ? "arrow.triangle.2.circlepath" : "stop.fill")
                }
                Text(command.buttonTitle)
            }
            .font(small ? .subheadline.bold() : .headline)
            .frame(maxWidth: .infinity, minHeight: large ? 52 : 44)
            .foregroundStyle(mode == .fullColor ? FeedPalette.surface : Color.primary)
            .background(mode == .fullColor ? tint : Color.primary.opacity(0.18),
                        in: RoundedRectangle(cornerRadius: small ? 13 : 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.spokenLabel)
    }
}
