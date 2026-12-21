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
            let days = Dictionary(grouping: feeds) { calendar.startOfDay(for: $0.start) }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section {
                    ForEach(days[day] ?? []) { feed in
                        Button { edit(feed) } label: { HistoryRow(feed: feed) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Edit this feed")
                            .accessibilityIdentifier("feed.edit.\(feed.id.uuidString)")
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

private struct HistoryRow: View {
    let feed: Feed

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
        return [
            "Started at \(FeedFormat.time(feed.start))",
            "Ended at \(FeedFormat.time(feed.end))",
            "Total \(FeedFormat.duration(feed.duration, spoken: true))"
        ].joined(separator: ". ") + ". " + sides.joined(separator: ". ")
    }
}
