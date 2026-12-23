import SwiftUI

struct PartnerSection: View {
    @ObservedObject var model: TrackerModel

    var body: some View {
        Section("Share feeding history") {
            if model.cloud.configured || SharedTracker.previewSharing {
                SharingRows(model: model, cloud: model.cloud)
            } else if CloudConfiguration.compiled == .productionPersonal {
                InvitationFailureView(failure: InvitationFailure(InvitationProblem.configuration, stage: .account))
            } else {
                Label("Feeds stay on this iPhone. Sharing is unavailable in this build.", systemImage: "person.2")
                    .font(.subheadline).foregroundStyle(Color.milkSecondary)
            }
            #if DEBUG && targetEnvironment(simulator)
            if let samples = model.samples {
                NavigationLink("Open sample tracker") {
                    SampleSharingView(model: samples, cloud: samples.cloud)
                }
                .accessibilityIdentifier("sharing.openSamples")
            }
            #endif
        }
        .listRowBackground(Color.milkSurface)
    }
}

struct CloudDataRows: View {
    @ObservedObject var model: TrackerModel

    var body: some View {
        if model.cloud.configured || SharedTracker.previewSharing {
            SyncRows(model: model, cloud: model.cloud)
        } else {
            LabeledContent("Personal history", value: "On this iPhone")
        }
    }
}

struct SyncNotice: View {
    @ObservedObject var model: TrackerModel

    var body: some View {
        if SharedTracker.isCloudLab {
            LabNotice(model: model, cloud: model.cloud)
        }
        if !model.state.conflicts.isEmpty {
            NavigationLink {
                ConflictReview(model: model)
            } label: {
                Label("Review possible duplicate feeds (\(model.state.conflicts.count))",
                      systemImage: "rectangle.on.rectangle")
                    .frame(minHeight: 44, alignment: .leading)
            }
            .font(.subheadline.weight(.medium))
        }
    }
}

private struct ConflictReview: View {
    @ObservedObject var model: TrackerModel

    var body: some View {
        List {
            if model.state.conflicts.isEmpty {
                Text("All caught up")
            }
            ForEach(model.state.conflicts) { conflict in
                ReviewRow(model: model, conflict: conflict)
            }
        }
        .navigationTitle("Review feeds")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ReviewRow: View {
    @ObservedObject var model: TrackerModel
    let conflict: FeedConflict
    @State private var end = Date()
    @State private var removing = false

    private var overlap: Bool { conflict.kind == .overlap }

    var body: some View {
        Section {
            if let current = conflict.current {
                details(current, title: "Current")
            }
            details(conflict.other, title: overlap ? "Overlapping feed" : "Other version")
            if let paused = conflict.other.timer?.pausedAt {
                Text("Paused at \(FeedFormat.time(paused))")
            } else if conflict.other.timer != nil && !model.state.isSample {
                DatePicker("Finish time", selection: $end, in: ...Date())
            }
            if overlap {
                Button("Keep both") { model.resolve(conflict, using: .dismiss, at: Date()) }
            } else {
                Button("Save as a separate feed") { model.resolve(conflict, using: .recover, at: end) }
                    .disabled(!model.state.isSample && (conflict.other.timer.map { end <= $0.sideStart } ?? false))
            }
            Button(overlap ? "Delete overlapping feed" : "Discard other version", role: .destructive) {
                removing = true
            }
            .confirmationDialog("Remove the other feed or version?", isPresented: $removing, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    model.resolve(conflict, using: overlap ? .removeOther : .dismiss, at: Date())
                }
            } message: {
                Text("Deleting a shared feed also removes it on connected phones.")
            }
        } header: {
            Text(overlap ? "Overlapping times" : "Changes from two phones")
        }
    }

    private func label(_ id: UUID, date: Date) -> String {
        guard model.state.isSample else { return date.formatted(date: .abbreviated, time: .standard) }
        return "Sample · " + SampleClock.format(date) + " · " + id.uuidString.suffix(4)
    }

    private func details(_ row: SyncRecord, title: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            if let feed = row.feed {
                Text(label(feed.id, date: feed.start))
                Text("\(FeedFormat.duration(feed.duration)) · Last side \(feed.lastSide.rawValue)")
            } else if let timer = row.timer {
                Text(label(timer.id, date: timer.start))
                Text("Last side \(timer.side.rawValue) since \(model.state.isSample ? SampleClock.format(timer.sideStart) : timer.sideStart.formatted(date: .omitted, time: .standard))")
            } else {
                Text("Deleted")
            }
        }
    }
}
