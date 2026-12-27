#if !MILKTAP_APP || (DEBUG && targetEnvironment(simulator))
import AppIntents
import SwiftUI
import WidgetKit

/// The extension and the Simulator's visual checks use the same layout.
struct HomeFeedContent: View {
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.redactionReasons) private var redaction
    let surface: FeedSurface?
    let date: Date
    let family: WidgetFamily

    private var small: Bool { family == .systemSmall }
    private var large: Bool { family == .systemLarge }

    var body: some View {
        Group {
            // Redacting only text would still leave meaningful bar heights.
            if let surface, surface.available, surface.lab == SharedTracker.isCloudLab,
               !redaction.contains(.privacy) {
                VStack(alignment: .leading, spacing: large ? 9 : 5) {
                    if large { brand(surface) }
                    if small {
                        compact(surface)
                    } else {
                        columns(surface)
                    }
                    if large {
                        totals(surface)
                        if let counts = surface.counts {
                            trendsLink { FeedingWeekGraph(counts: counts) }
                                .frame(maxHeight: .infinity)
                        }
                    }
                    HStack(spacing: small ? 6 : 10) {
                        action(surface.leftButton, surface: surface, tint: Color.milkPurple)
                        if surface.running && !surface.paused && !small {
                            action(.pause, surface: surface, tint: Color.milkInk)
                        }
                        action(surface.rightButton, surface: surface, tint: Color.milkBerry)
                    }
                    .layoutPriority(1)
                }
            } else {
                Label("Open Milk Tap", systemImage: "lock.fill")
                    .font(.headline)
                    .accessibilityHint("Check sharing and widget privacy in Settings.")
            }
        }
        .fontDesign(.rounded)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(Color.milkInk)
        .padding(.horizontal, small ? 11 : large ? 18 : 15)
        .padding(.vertical, small ? 9 : large ? 15 : 11)
    }

    private func brand(_ surface: FeedSurface) -> some View {
        HStack {
            Label {
                Text("Milk Tap").fontWeight(.heavy)
            } icon: {
                if mode == .fullColor {
                    MilkDrop(size: 24)
                } else {
                    Image(systemName: "drop.fill")
                }
            }
            .widgetAccentable()
            Spacer()
            if let due = surface.reminder {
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
        .foregroundStyle(Color.milkPurple)
    }

    private func compact(_ surface: FeedSurface) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ViewThatFits(in: .vertical) {
                recap(surface, includeDuration: true)
                recap(surface, includeDuration: false)
            }
            if let counts = surface.counts {
                Text("\(quantity(counts.rolling)) · 24h")
                    .font(.subheadline.bold())
                    .monospacedDigit()
                    .foregroundStyle(Color.milkPurple)
                    .accessibilityLabel("\(quantity(counts.rolling)) in the last 24 hours")
                    .accessibilityHint("Open Feeding Trends")
                    .layoutPriority(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .privacySensitive()
    }

    private func columns(_ surface: FeedSurface) -> some View {
        HStack(spacing: 12) {
            recap(surface, includeDuration: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let counts = surface.counts, let today = counts.today {
                Divider().frame(height: large ? 64 : 54)
                trendsLink {
                    VStack(alignment: .leading, spacing: large ? 7 : 3) {
                        metric(today, label: counts.since(at: date))
                        metric(counts.rolling, label: "Last 24 hours")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
            }
        }
        .frame(maxHeight: large && surface.counts != nil ? nil : .infinity)
        .privacySensitive()
    }

    private func metric(_ count: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(quantity(count))
                .font(.system(large ? .title3 : .headline, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.milkInk)
            Text(label)
                .font(.caption)
                .foregroundStyle(Color.milkPurple)
        }
        .accessibilityElement(children: .combine)
    }

    private func quantity(_ count: Int) -> String { count == 1 ? "1 feed" : "\(count) feeds" }

    private func recap(_ surface: FeedSurface, includeDuration: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let side = surface.side {
                HStack(spacing: 4) {
                    if !large {
                        Image(systemName: "drop.fill")
                            .widgetAccentable()
                            .accessibilityHidden(true)
                    }
                    Text(surface.paused ? "Paused · \(name(side))" : (surface.running ? "Feeding \(side.rawValue)" : "Last feed · \(name(side))"))
                }
                .foregroundStyle(Color.milkPurple)
                .font(small ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                Group {
                    if let current = surface.current {
                        LiveClock(start: current.clockStart, pausedAt: current.pausedAt)
                            .accessibilityLabel("Total feeding time")
                    } else if let last = surface.last {
                        elapsed(last)
                            .accessibilityLabel("Time since the last feed started")
                            .accessibilityValue(elapsed(last))
                    }
                }
                // The localised relative string can include hours, minutes
                // and a suffix. Reserve the larger type for the numeric clock.
                .font(.system(surface.running && !small ? (large ? .largeTitle : .title) : .title2,
                              design: .rounded, weight: .semibold))
                .allowsTightening(true)
                .minimumScaleFactor(0.6)
                .monospacedDigit()
                if includeDuration, let last = surface.last {
                    if surface.running {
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
                    } else {
                        Text("Duration \(length(last.duration))")
                            .font(large ? .subheadline : .caption)
                            .accessibilityLabel("Duration \(spoken(last.duration))")
                    }
                }
            } else {
                if !large {
                    Label("Milk Tap", systemImage: "drop.fill")
                        .font(.caption.bold())
                        .foregroundStyle(Color.milkPurple)
                }
                Text("Ready to feed")
                    .font(.system(small ? .headline : .title2, design: .rounded, weight: .semibold))
            }
        }
    }

    @ViewBuilder
    private func totals(_ surface: FeedSurface) -> some View {
        if let current = surface.current {
            SideTotals(state: current)
        } else if let last = surface.last {
            HStack {
                Text("Left \(length(last.left))")
                Spacer()
                Text("Right \(length(last.right))")
            }
            .font(.subheadline)
            .foregroundStyle(Color.milkPurple)
            .accessibilityLabel("Last feed, left \(spoken(last.left)), right \(spoken(last.right))")
            .privacySensitive()
        }
    }

    private func elapsed(_ last: FeedSurface.Completed) -> Text {
        Text("\(Text(last.start, style: .relative)) ago")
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

    private func trendsLink<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if MILKTAP_APP
        content()
        #else
        Link(destination: FeedWidgetCounts.trendsURL, label: content)
            .buttonStyle(.plain)
            .accessibilityHint("Open Feeding Trends")
        #endif
    }

    private func action(_ command: FeedCommand, surface: FeedSurface, tint: Color) -> some View {
        let label = HStack(spacing: 6) {
            if !small && !command.startsFeed && (large || surface.paused) {
                Image(systemName: command.icon)
            }
            Text(command.buttonTitle)
        }
        .font(small ? .subheadline.bold() : .headline)
        .frame(maxWidth: .infinity, minHeight: large ? 52 : 44)
        .foregroundStyle(mode == .fullColor ? Color.milkBackground : Color.primary)
        .background(mode == .fullColor ? tint : Color.primary.opacity(0.18),
                    in: Capsule())
        .contentShape(Rectangle())
        #if MILKTAP_APP
        return label
        #else
        return Button(intent: surface.intent(command)) { label }
            .buttonStyle(.plain)
            .accessibilityLabel(command.spokenLabel)
        #endif
    }
}

/// Seven equal columns. A zero has a baseline, an untracked day has a dash,
/// and an open circle distinguishes the partial day even in tinted mode.
private struct FeedingWeekGraph: View {
    let counts: FeedWidgetCounts
    private var peak: Int { max(1, counts.week.map(\.count).max() ?? 0) }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Last 7 feeding days")
                Spacer()
                Label("In progress", systemImage: "circle.dotted")
                    .foregroundStyle(Color.milkBerry)
            }
            .font(.caption.weight(.semibold))
            GeometryReader { frame in
                let showCounts = frame.size.height >= 51
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(counts.week) { day in
                        column(day, showCount: showCounts)
                    }
                }
                .frame(width: frame.size.width, height: frame.size.height)
            }
        }
        .padding(.top, 5)
        .overlay(alignment: .top) { Divider() }
        .contentShape(Rectangle())
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last seven feeding days")
        .accessibilityValue(counts.week.map { day in
            let count = day.isTracked || day.isCurrent ? String(day.count) : "before tracking"
            return counts.weekday(day.start) + ", " + count + (day.isCurrent ? " so far" : "")
        }.joined(separator: ". "))
    }

    private func column(_ day: FeedingDay, showCount: Bool) -> some View {
        let tint = day.isCurrent ? Color.milkBerry : Color.milkPurple
        let visible = day.isTracked || day.isCurrent
        return VStack(spacing: 3) {
            if showCount {
                Text(visible ? String(day.count) : "–")
                    .font(.caption2.bold())
                    .monospacedDigit()
            }
            GeometryReader { slot in
                let height = slot.size.height * CGFloat(day.count) / CGFloat(peak)
                if visible {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(tint.opacity(day.count == 0 ? 0.5 : 1))
                        .frame(width: min(22, slot.size.width * 0.7), height: max(2, height))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            HStack(spacing: 1) {
                if day.isCurrent { Image(systemName: "circle.dotted") }
                Text(counts.weekday(day.start))
            }
            .font(.caption2.weight(day.isCurrent ? .bold : .regular))
        }
        .foregroundStyle(tint)
        .frame(maxWidth: .infinity)
    }
}
#endif
