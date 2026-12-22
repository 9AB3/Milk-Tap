import SwiftUI

struct PartnerSection: View {
    @ObservedObject var model: TrackerModel

    var body: some View {
        Section("Partner Sharing") {
            #if DEBUG
            if SharedTracker.isCloudLab {
                SharingRows(model: model, cloud: model.cloud)
            } else {
                offline
            }
            #else
            offline
            #endif
        }
        .listRowBackground(Color.milkSurface)
    }

    private var offline: some View {
        Label("Partner sharing is unavailable in this offline build. Your feeds stay on this iPhone.",
              systemImage: "person.2")
            .font(.subheadline)
            .foregroundStyle(Color.milkSecondary)
    }
}

struct CloudDataRows: View {
    @ObservedObject var model: TrackerModel

    var body: some View {
        #if DEBUG
        if SharedTracker.isCloudLab {
            SyncRows(model: model, cloud: model.cloud)
        } else {
            offline
        }
        #else
        offline
        #endif
    }

    private var offline: some View {
        LabeledContent("iCloud sync", value: "Unavailable")
    }
}

struct SyncNotice: View {
    @ObservedObject var model: TrackerModel

    var body: some View {
        #if DEBUG
        if SharedTracker.isCloudLab {
            LabNotice(model: model, cloud: model.cloud)
        }
        #endif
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
            if conflict.other.timer != nil {
                DatePicker("Finish time", selection: $end, in: ...Date())
            }
            if overlap {
                Button("Keep both") { model.resolve(conflict, using: .dismiss, at: Date()) }
            } else {
                Button("Save as a separate feed") { model.resolve(conflict, using: .recover, at: end) }
                    .disabled(conflict.other.timer.map { end <= $0.sideStart } ?? false)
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

    private func details(_ row: SyncRecord, title: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            if let feed = row.feed {
                Text(feed.start.formatted(date: .abbreviated, time: .standard))
                Text("\(FeedFormat.duration(feed.duration)) · Last side \(feed.lastSide.rawValue)")
            } else if let timer = row.timer {
                Text(timer.start.formatted(date: .abbreviated, time: .standard))
                Text("Last side \(timer.side.rawValue) since \(timer.sideStart.formatted(date: .omitted, time: .standard))")
            } else {
                Text("Deleted")
            }
        }
    }
}
