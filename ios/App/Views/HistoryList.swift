import SwiftUI

struct HistoryList: View {
    let feeds: [Feed]
    let edit: (Feed) -> Void

    var body: some View {
        if feeds.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "clock")
                    .font(.title)
                    .foregroundStyle(Color.milkRose)
                    .padding(14)
                    .background(Color.milkPetal, in: Circle())
                    .accessibilityHidden(true)
                Text("No feeds yet")
                    .font(.headline)
                    .foregroundStyle(Color.milkInk)
                Text("Finish a feed or add one you missed. Your history will appear here.")
                    .font(.subheadline)
                    .foregroundStyle(Color.milkSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(28)
            .frame(maxWidth: .infinity)
            .background(Color.milkSurface, in: RoundedRectangle(cornerRadius: 22))
        } else {
            let calendar = Calendar.current
            // The prior start can be in another day. Pair the chronological
            // neighbours before grouping rather than comparing within a section.
            let rows = feeds.indices.map { index in
                HistoryItem(feed: feeds[index], previous: index + 1 < feeds.count ? feeds[index + 1] : nil)
            }
            let days = Dictionary(grouping: rows) { calendar.startOfDay(for: $0.feed.start) }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section {
                    ForEach(days[day] ?? []) { item in
                        Button { edit(item.feed) } label: { HistoryRow(feed: item.feed, interval: item.interval) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Edit this feed")
                            .accessibilityIdentifier("feed.edit.\(item.id.uuidString)")
                    }
                } header: {
                    Text(FeedFormat.day(day))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.milkSecondary)
                        .padding(.top, 6)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
    }
}

private struct HistoryItem: Identifiable {
    let feed: Feed
    let previous: Feed?
    var id: UUID { feed.id }
    var interval: TimeInterval? { previous.map { feed.interval(since: $0) } }
}

private struct HistoryRow: View {
    let feed: Feed
    let interval: TimeInterval?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        time
                        Spacer()
                        duration
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 2) {
                        time
                        duration
                    }
                }
                .font(.headline)
                .foregroundStyle(Color.milkInk)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { breakdown }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) { breakdown }
                }
                .font(.subheadline)
                .foregroundStyle(Color.milkSecondary)
                if let interval {
                    Text("\(FeedFormat.duration(interval)) since previous start")
                        .font(.caption)
                        .foregroundStyle(Color.milkSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.milkSecondary)
        }
        .padding(17)
        .background(Color.milkSurface, in: RoundedRectangle(cornerRadius: 20))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenSummary)
    }

    private var time: some View {
        Text(FeedFormat.time(feed.start))
    }

    private var duration: some View {
        Text(FeedFormat.duration(feed.duration))
    }

    private var breakdown: some View {
        ForEach(Side.allCases, id: \.self) { side in
            let amount = feed.duration(on: side)
            if amount > 0 {
                HStack(spacing: 6) {
                    Circle().fill(side == .left ? Color.milkSage : .milkRose)
                        .frame(width: 8, height: 8)
                    Text("\(side.displayName) \(FeedFormat.duration(amount))")
                }
            }
        }
    }

    private var spokenSummary: String {
        let sides = Side.allCases.compactMap { side -> String? in
            let amount = feed.duration(on: side)
            return amount > 0 ? "\(side.displayName) \(FeedFormat.duration(amount, spoken: true))" : nil
        }
        var phrases = [
            "Started at \(FeedFormat.time(feed.start))",
            "Ended at \(FeedFormat.time(feed.end))",
            "Total \(FeedFormat.duration(feed.duration, spoken: true))"
        ] + sides
        if let interval {
            phrases.append("\(FeedFormat.duration(interval, spoken: true)) since previous start")
        }
        return phrases.joined(separator: ". ")
    }
}
