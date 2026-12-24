import SwiftUI

/// A wall-clock choice, independent of the time zone or DST on the date of
/// editing. The reporting calendar resolves the chosen minute on each date.
enum FeedingDayClock {
    static let zone = TimeZone(secondsFromGMT: 0)!

    static func date(minutes: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(minutes * 60))
    }

    static func minutes(_ date: Date) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    static func label(minutes: Int) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return date(minutes: minutes).formatted(style)
    }
}

struct FeedingPreferences: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var editing = false

    var body: some View {
        let minutes = model.state.feedingDayMinutes
        let value = FeedingDayClock.label(minutes: minutes)
        Section {
            Button { editing = true } label: {
                LabeledContent {
                    Text(value)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.milkPurple)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.milkTint, in: RoundedRectangle(cornerRadius: 10))
                } label: {
                    Text("Feeding day starts at").foregroundStyle(Color.milkInk)
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Feeding day starts at")
            .accessibilityValue(value)
            .accessibilityIdentifier("settings.feedingDay")
            .sheet(isPresented: $editing) {
                FeedingDayPicker(minutes: minutes) { model.setFeedingDay($0) }
            }
            .onChange(of: model.state.binding) { editing = false }
            .onChange(of: minutes) { editing = false }
        } header: {
            Text("Feeding preferences")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose when your feeding day begins. Feeds recorded before this time count towards the previous day.")
                if model.state.binding != nil {
                    if let zone = model.state.reportingTimeZone {
                        Text("This history uses \(zone.identifier.replacingOccurrences(of: "_", with: " ")), even when travelling. Changes apply to both partners.")
                    } else {
                        Text("Connected partners use the same start time and the owner’s reporting time zone after sync.")
                    }
                    if let issue = cloud.feedingDayIssue {
                        Label(issue, systemImage: "icloud.slash")
                    } else if model.state.feedingDayPending {
                        Label("Feeding day change waiting to sync", systemImage: "icloud.and.arrow.up")
                    }
                }
            }
        }
        .listRowBackground(Color.milkSurface)
    }
}

private struct FeedingDayPicker: View {
    @State private var time: Date
    let save: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    init(minutes: Int, save: @escaping (Int) -> Void) {
        _time = State(initialValue: FeedingDayClock.date(minutes: minutes))
        self.save = save
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Feeding day starts at", selection: $time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .environment(\.timeZone, FeedingDayClock.zone)
                    .accessibilityIdentifier("settings.dayPicker")
                Text("This regroups past feeds without changing their times or the last 24 hours.")
                    .font(.subheadline)
                    .foregroundStyle(Color.milkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .frame(maxWidth: .infinity)
            .background(Color.milkBackground)
            .navigationTitle("Feeding day starts at")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save(FeedingDayClock.minutes(time))
                        dismiss()
                    }
                    .accessibilityIdentifier("settings.daySave")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .tint(.milkPurple)
    }
}
