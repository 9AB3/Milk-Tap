import SwiftUI

struct HistoryList: View {
    let feeds: [Feed]
    let edit: (Feed) -> Void

    var body: some View {
        if feeds.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "clock")
                    .font(.title)
                    .foregroundStyle(Color.milkBerry)
                    .padding(14)
                    .background(Color.milkBlush, in: Circle())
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
            // One lazy child per stable id. Avoid grouping and sorting
            // the entire log into nested sections when an editor on
            // another screen changes a single session.
            ForEach(HistoryRows(feeds: feeds)) { item in
                VStack(alignment: .leading, spacing: 12) {
                    if item.beginsDay(in: .current) {
                        Text(FeedFormat.day(item.feed.start))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.milkSecondary)
                            .padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Button { edit(item.feed) } label: {
                        HistoryRow(feed: item.feed, interval: item.interval)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edit this feed")
                    .accessibilityIdentifier("feed.edit.\(item.id.uuidString)")
                }
            }
        }
    }
}

/// A view over the newest-first index. Compute headers only as rows
/// appear. Intervals still cross midnight and use the original starts.
struct HistoryRows: RandomAccessCollection {
    struct Item: Identifiable {
        let feed: Feed
        let newerStart: Date?
        let older: Feed?
        var id: UUID { feed.id }
        var interval: TimeInterval? { older.map { feed.interval(since: $0) } }

        func beginsDay(in calendar: Calendar) -> Bool {
            guard let newerStart else { return true }
            return !calendar.isDate(feed.start, inSameDayAs: newerStart)
        }
    }

    let feeds: [Feed]
    var startIndex: Int { feeds.startIndex }
    var endIndex: Int { feeds.endIndex }
    subscript(index: Int) -> Item {
        Item(feed: feeds[index],
             newerStart: index > startIndex ? feeds[index - 1].start : nil,
             older: index + 1 < endIndex ? feeds[index + 1] : nil)
    }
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
        .overlay {
            RoundedRectangle(cornerRadius: 20).strokeBorder(Color.milkInk.opacity(0.1))
                .allowsHitTesting(false)
        }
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
                    Image(systemName: "drop.fill")
                        .font(.caption)
                        .foregroundStyle(side == .left ? Color.milkPurple : .milkBerry)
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
