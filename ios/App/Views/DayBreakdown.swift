import SwiftUI

struct DayBreakdown: View {
    let day: FeedingDay
    let sessions: [FeedingSession]
    let calendar: Calendar
    let edit: (Feed) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Only the selected day's rows are passed in. Keep their layout
        // stable while the editor dismisses over a scrolled chart.
        VStack(spacing: 0) {
            summary
            if sessions.isEmpty {
                Text(day.isTracked ? "No feeds recorded for this feeding day." : "No records for this feeding day.")
                    .font(.subheadline).foregroundStyle(Color.milkSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(20)
            }
            ForEach(sessions) { session in
                if let feed = session.feed {
                    Button { edit(feed) } label: { row(session) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(spokenSummary(session))
                        .accessibilityHint("Edit this feed")
                        .accessibilityIdentifier("trends.edit.\(session.id.uuidString)")
                } else {
                    row(session)
                }
                if session.id != sessions.last?.id { Divider().padding(.horizontal, 16) }
            }
        }
        .background(Color.milkSurface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.bottom, 12)
    }

    private var summary: some View {
        let total = sessions.reduce(0) { $0 + $1.duration }
        let active = sessions.first { $0.active != nil }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
                                                 : AnyLayout(HStackLayout())
        return layout {
            Text(ReportingFormat.count(day.count) + (day.isCurrent ? " so far" : ""))
                .font(.headline).accessibilityIdentifier("trends.dayCount")
            if !typeSize.isAccessibilitySize { Spacer(minLength: 6) }
            HStack(spacing: 5) {
                Image(systemName: "timer").accessibilityHidden(true)
                if let active, let timer = active.active, !timer.isPaused {
                    clock(start: timer.timerOrigin.addingTimeInterval(-(total - active.duration)))
                } else {
                    Text(total == 0 ? "0 min" : FeedFormat.duration(total))
                }
                Text("total")
            }
            .font(.subheadline.weight(.medium))
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.milkTint)
    }

    private func row(_ session: FeedingSession) -> some View {
        let overnight = !calendar.isDate(session.start, inSameDayAs: day.start)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                                 : AnyLayout(HStackLayout(spacing: 10))
        return HStack {
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ReportingFormat.time(session.start, calendar: calendar))
                        .fontWeight(.medium)
                    if overnight {
                        Text("Next day").font(.caption).foregroundStyle(Color.milkSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(side(session)).foregroundStyle(Color.milkSecondary)
                    if session.active != nil {
                        Text(session.active?.isPaused == true ? "Paused" : "Active").font(.caption.bold()).foregroundStyle(Color.milkBerry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let timer = session.active, !timer.isPaused {
                    clock(start: timer.timerOrigin)
                } else {
                    Text(FeedFormat.duration(session.duration))
                }
            }
            if session.feed != nil {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .foregroundStyle(Color.milkSecondary).accessibilityHidden(true)
            }
        }
        .font(.subheadline)
        .frame(minHeight: 48)
        .padding(.vertical, 6)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func side(_ session: FeedingSession) -> String {
        if let active = session.active {
            return active.segments.isEmpty ? active.side.displayName : "Both"
        }
        if let feed = session.feed { return feed.segments.count > 1 ? "Both" : feed.lastSide.displayName }
        return ""
    }

    private func spokenSummary(_ session: FeedingSession) -> String {
        let time = ReportingFormat.time(session.start, calendar: calendar)
        let start = calendar.isDate(session.start, inSameDayAs: day.start) ? time : "Next day, " + time
        return [start, side(session), FeedFormat.duration(session.duration, spoken: true)].joined(separator: ", ")
    }

    private func clock(start: Date) -> some View {
        Text(timerInterval: start...max(start, .distantFuture), countsDown: false)
            .monospacedDigit()
    }
}
