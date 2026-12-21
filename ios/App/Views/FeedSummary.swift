import SwiftUI
import UserNotifications

struct FeedSummary: View {
    @ObservedObject var model: TrackerModel
    let last: Feed?
    @State private var discardRevision: UUID?

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    if let active = model.state.active {
                        HStack {
                            Text("Feeding on the \(active.side.rawValue)")
                                .font(.headline)
                            Spacer()
                            Button {
                                discardRevision = active.revision
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Discard active feed")
                            .accessibilityIdentifier("feed.discard")
                            .confirmationDialog("Discard this feed without saving?", isPresented: Binding(
                                get: { discardRevision != nil }, set: { if !$0 { discardRevision = nil } }
                            ), titleVisibility: .visible) {
                                if let revision = discardRevision {
                                    Button("Discard feed", role: .destructive) {
                                        model.perform(.discard(revision))
                                    }
                                }
                                Button("Keep feeding", role: .cancel) {}
                            }
                        }
                        Text(active.start, style: .timer)
                            .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                            .monospacedDigit()
                            .accessibilityLabel("Total feeding time")
                            .accessibilityValue(Text(active.start, style: .timer))
                        Text("Started at \(FeedFormat.time(active.start))")
                            .font(.subheadline)
                        if !active.segments.isEmpty {
                            Text("\(active.side.displayName) since \(FeedFormat.time(active.sideStart))")
                                .font(.subheadline)
                        }
                    } else if let last {
                        Text("Last feed ended on the \(last.lastSide.rawValue)")
                            .font(.headline)
                        Text(since(last.end, now: timeline.date))
                            .font(.system(.largeTitle, design: .serif, weight: .medium))
                        Text("\(FeedFormat.duration(last.duration)) · Ended at \(FeedFormat.time(last.end))")
                            .font(.subheadline)
                    } else {
                        Text("Ready to feed")
                            .font(.system(.largeTitle, design: .serif, weight: .medium))
                        Text("Tap Left or Right to start the timer.")
                            .font(.body)
                    }
                }
                .foregroundStyle(Color.milkInk)
                .padding(22)
                .frame(maxWidth: .infinity, minHeight: 144, alignment: .leading)
                .background(alignment: .bottomTrailing) {
                    Sprig().frame(width: 105, height: 144).accessibilityHidden(true)
                }

                NavigationLink {
                    SettingsView(model: model)
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                reminderLabel
                                Spacer(minLength: 8)
                                reminderTime(now: timeline.date)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                reminderLabel
                                reminderTime(now: timeline.date)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let warning = reminderWarning {
                            Label(warning, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(Color.milkRose)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.milkInk)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .background(Color.milkSurface)
                }
                .accessibilityHint("Opens settings")
                .accessibilityIdentifier("home.reminder")
            }
        }
        .background(LinearGradient(
            colors: [.milkTint, .milkTint.opacity(0.65)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        ))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: Color.milkInk.opacity(0.045), radius: 10, y: 3)
    }

    private var reminderLabel: some View {
        Label("Next reminder", systemImage: "bell")
    }

    private var reminderWarning: String? {
        guard model.state.settings.remindersEnabled else { return nil }
        if model.notificationAccess == .denied { return "Notifications are off in iPhone Settings." }
        if model.schedulingFailed { return "Couldn’t update the reminder. Check settings." }
        if !model.soundsAllowed { return "Notification sounds are off." }
        return nil
    }

    private func reminderTime(now: Date) -> some View {
        HStack(spacing: 6) {
            Text(reminderDescription(now: now)).fontWeight(.semibold)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .accessibilityHidden(true)
        }
    }

    private func reminderDescription(now: Date) -> String {
        guard model.state.settings.remindersEnabled else { return "Off" }
        guard model.state.active == nil else { return "After this feed" }
        guard last != nil else { return "After first feed" }
        guard let next = model.state.nextReminder(now: now) else { return "None scheduled" }
        if Calendar.current.isDate(next, inSameDayAs: now) { return FeedFormat.time(next) }
        return next.formatted(date: .abbreviated, time: .shortened)
    }

    private func since(_ date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "Just now" }
        if minutes < 1_440 { return "\(FeedFormat.duration(TimeInterval(minutes * 60))) ago" }
        return FeedFormat.day(date)
    }
}

// A quiet, decorative leaf motif. Its mask keeps text legible when it wraps.
private struct Sprig: View {
    var body: some View {
        Canvas { context, _ in
            var stem = Path()
            stem.move(to: CGPoint(x: 96, y: 148))
            stem.addQuadCurve(to: CGPoint(x: 58, y: 42), control: CGPoint(x: 50, y: 98))
            context.stroke(stem, with: .color(.milkSage.opacity(0.25)), lineWidth: 1.5)
            context.fill(leaf(from: CGPoint(x: 58, y: 56), to: CGPoint(x: 92, y: 2)),
                         with: .color(.milkRose.opacity(0.26)))
            context.fill(leaf(from: CGPoint(x: 59, y: 86), to: CGPoint(x: 10, y: 28)),
                         with: .color(.milkSage.opacity(0.28)))
            context.fill(leaf(from: CGPoint(x: 66, y: 105), to: CGPoint(x: 113, y: 44)),
                         with: .color(.milkSage.opacity(0.21)))
            context.fill(leaf(from: CGPoint(x: 81, y: 132), to: CGPoint(x: 4, y: 91)),
                         with: .color(.milkSage.opacity(0.25)))
        }
        .mask(LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing))
    }

    private func leaf(from base: CGPoint, to tip: CGPoint) -> Path {
        let dx = tip.x - base.x
        let dy = tip.y - base.y
        var path = Path()
        path.move(to: base)
        for sign: CGFloat in [1, -1] {
            path.addQuadCurve(to: sign > 0 ? tip : base, control: CGPoint(
                x: base.x + dx * 0.5 - sign * dy * 0.36,
                y: base.y + dy * 0.5 + sign * dx * 0.36
            ))
        }
        path.closeSubpath()
        return path
    }
}
