import SwiftUI

struct FeedEditor: View {
    let original: Feed?
    let feeds: [Feed]
    let save: (Feed?) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: FeedDraft
    @State private var confirmsDeletion = false
    @State private var showSeconds = false
    @State private var problem: String?

    init(original: Feed?, feeds: [Feed], save: @escaping (Feed?) -> String?) {
        self.original = original
        self.feeds = feeds
        self.save = save
        _draft = State(initialValue: FeedDraft(original))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("First side") {
                    Picker("First side", selection: $draft.firstSide) {
                        ForEach(Side.allCases, id: \.self) { side in
                            Text(side.displayName).tag(side)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Color.milkSurface)

                Section {
                    timeField("Start", date: $draft.start)
                    ForEach($draft.switches) { $point in
                        switchField(point: $point)
                    }
                    timeField("End", date: $draft.end)
                    Button("Add a switch", systemImage: "arrow.triangle.2.circlepath") {
                        draft.addSwitch()
                    }
                    .disabled(draft.switches.count >= 255 || draft.lastStart >= draft.end)
                    .accessibilityIdentifier("editor.switch")
                    Toggle("Adjust seconds", isOn: $showSeconds)
                } header: {
                    Text("Times")
                } footer: {
                    if overlaps {
                        Label("This overlaps another feed in history.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.milkBerry)
                    }
                }
                .listRowBackground(Color.milkSurface)

                if !draft.breaks.isEmpty {
                    Section("Breaks excluded from feeding time") {
                        ForEach(draft.breaks, id: \.start) { gap in
                            LabeledContent(FeedFormat.time(gap.start), value: FeedFormat.duration(gap.duration))
                        }
                    }
                    .listRowBackground(Color.milkSurface)
                }
                if (try? draft.feed.validate()) != nil {
                    Section {
                        ForEach(Side.allCases, id: \.self) { side in
                            let amount = draft.feed.duration(on: side)
                            if amount > 0 {
                                LabeledContent(side.displayName, value: FeedFormat.duration(amount))
                            }
                        }
                        LabeledContent("Total", value: FeedFormat.duration(draft.feed.duration))
                            .fontWeight(.semibold)
                    }
                    .listRowBackground(Color.milkSurface)
                }
                if original != nil {
                    Section {
                        Button("Delete feed", role: .destructive) {
                            confirmsDeletion = true
                        }
                        .accessibilityIdentifier("editor.delete")
                        .alert("Delete this feed?", isPresented: $confirmsDeletion) {
                            Button("Delete", role: .destructive) { commit(nil) }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This feed will be removed from your history and any synced devices.")
                        }
                    }
                    .listRowBackground(Color.milkSurface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.milkBackground)
            .navigationTitle(original == nil ? "Add feed" : "Edit feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("editor.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { commit(draft.feed) }
                        .disabled(draft.feed == original)
                        .accessibilityIdentifier("editor.save")
                }
            }
            .alert("Couldn’t save changes", isPresented: Binding(
                get: { problem != nil }, set: { if !$0 { problem = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
        .tint(.milkPurple)
    }

    private var overlaps: Bool {
        feeds.contains { $0.id != draft.id && $0.start < draft.end && $0.end > draft.start }
    }

    private func switchField(point: Binding<FeedDraft.Switch>) -> some View {
        let id = point.wrappedValue.id
        let index = draft.switches.firstIndex { $0.id == id } ?? 0
        let side = index.isMultiple(of: 2) ? draft.firstSide.opposite : draft.firstSide
        return VStack(alignment: .leading) {
            HStack {
                Text("Switch \(index + 1) to \(side.displayName)")
                Spacer()
                Button(role: .destructive) {
                    draft.switches.removeAll { $0.id == id }
                } label: {
                    Image(systemName: "minus.circle")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove switch \(index + 1)")
            }
            timeField("Switch \(index + 1)", date: point.time, showTitle: false)
        }
    }

    @ViewBuilder
    private func timeField(_ label: String, date: Binding<Date>, showTitle: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if showTitle { Text(label) }
            DatePicker(label, selection: date, displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.compact)
                .labelsHidden()
                .accessibilityLabel(label)
        }
        .padding(.vertical, 4)
        if showSeconds {
            let seconds = Binding<Int>(
                get: { Calendar.current.component(.second, from: date.wrappedValue) },
                set: { value in
                    let minute = floor(date.wrappedValue.timeIntervalSince1970 / 60) * 60
                    date.wrappedValue = Date(timeIntervalSince1970: minute + Double(value))
                }
            )
            Stepper("\(label) seconds: \(seconds.wrappedValue)", value: seconds, in: 0...59)
                .font(.subheadline)
        }
    }

    private func commit(_ value: Feed?) {
        if let value {
            do {
                var check = TrackerState()
                try check.apply(.save(value))
            } catch {
                problem = error.localizedDescription
                return
            }
        }
        if let error = save(value) {
            problem = error
        } else {
            dismiss()
        }
    }
}

// Each switch is one shared boundary, so correcting it never creates a gap.
private struct FeedDraft {
    struct Switch: Identifiable {
        let id = UUID()
        var time: Date
    }

    let id: UUID
    var firstSide: Side
    var start: Date
    var end: Date
    var switches: [Switch]
    let breaks: [FeedBreak]

    init(_ original: Feed?, now: Date = Date()) {
        let minute = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60) * 60)
        id = original?.id ?? UUID()
        breaks = original?.breaks ?? []
        firstSide = original?.segments.first?.side ?? .left
        start = original?.start ?? minute.addingTimeInterval(-600)
        end = original?.end ?? minute
        switches = original?.segments.dropFirst().map { Switch(time: $0.start) } ?? []
    }

    var lastStart: Date { switches.last?.time ?? start }

    mutating func addSwitch() {
        let middle = lastStart.addingTimeInterval(end.timeIntervalSince(lastStart) / 2)
        let minute = Date(timeIntervalSince1970: (middle.timeIntervalSince1970 / 60).rounded() * 60)
        let time = minute > lastStart && minute < end ? minute : middle
        switches.append(Switch(time: time))
    }

    var feed: Feed {
        let boundaries = [start] + switches.map(\.time) + [end]
        // Keep each original break exactly once, even in an invalid draft.
        // Validation rejects a boundary inside a break instead of dropping it.
        var segments = boundaries.indices.dropLast().map { index in
            Segment(
                side: index.isMultiple(of: 2) ? firstSide : firstSide.opposite,
                start: boundaries[index], end: boundaries[index + 1]
            )
        }
        for gap in breaks {
            let index = segments.lastIndex { $0.start < gap.start } ?? 0
            let existing = segments[index].breaks ?? []
            segments[index].breaks = existing + [gap]
        }
        return Feed(id: id, segments: segments)
    }
}
