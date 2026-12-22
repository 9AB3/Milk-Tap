#if DEBUG
import CloudKit
import SwiftUI

struct LabNotice: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator

    var body: some View {
        NavigationLink {
            SettingsView(model: model)
        } label: {
            VStack(alignment: .leading) {
                Label("Cloud lab · Fictional feeds only", systemImage: "testtube.2").bold()
                if let issue = cloud.issue { Text(issue) }
                else if cloud.busy { Text("Syncing…") }
                else if !model.state.pendingChanges.isEmpty { Text("Changes pending") }
            }
            .font(.footnote)
            .multilineTextAlignment(.leading)
        }
    }
}

struct SyncRows: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var confirm = false

    var body: some View {
        Toggle("iCloud sync", isOn: Binding(
            get: { model.state.syncEnabled },
            set: { if $0 { confirm = true } else { cloud.pause() } }
        ))
        .disabled(!cloud.configured || cloud.busy)
        .confirmationDialog("Enable iCloud sync for fictional feeds?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Enable sync") { cloud.enable(snapshot: model.state) }
        } message: {
            Text("This combines all test feeds on this iPhone with the current Apple Account’s iCloud history. Any partner already connected there can read, edit and delete them. Only use fictional records.")
        }
        .alert("Share this iPhone’s history too?", isPresented: Binding(
            get: { cloud.existingShare != nil },
            set: { if !$0 { cloud.existingShare = nil } }
        ), presenting: cloud.existingShare) { existing in
            Button("Keep separate", role: .cancel) {}
            Button("Share these feeds") {
                cloud.enable(snapshot: existing.snapshot, approved: existing)
            }
        } message: { existing in
            Text("Your iCloud history is already shared with \(existing.name ?? "a partner"). They can read and change all \(existing.snapshot.feeds.count) local feeds and any active timer. Keep separate to leave sync off.")
        }
        if cloud.missingZone {
            RecreateButton(model: model, cloud: cloud)
        }
        if model.state.binding != nil && !model.state.syncEnabled {
            Text("Paused. Edits stay on this iPhone until you resume. Access checks continue. Pausing doesn’t revoke a partner’s access.")
                .font(.footnote)
        }
        if model.state.quarantinedChangeCount > 0 {
            Text("Unsent shared updates are set aside on this iPhone. Rejoin that same history with the original Apple Account to recover them.")
                .font(.footnote)
        }
        if cloud.partner == nil && model.state.binding?.shared != true {
            SyncStatus(model: model, cloud: cloud)
        }
        Text("Use fictional records only. Sync includes deletions. Keep an independent export for recovery.")
            .font(.footnote).foregroundStyle(Color.milkSecondary)
    }
}

private struct RecreateButton: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var confirm = false

    var body: some View {
        Button("Recreate missing iCloud history") { confirm = true }
            .disabled(cloud.busy)
            .confirmationDialog("Upload this iPhone’s fictional history again?", isPresented: $confirm,
                                titleVisibility: .visible) {
                Button("Upload again") { cloud.enable(snapshot: model.state, recreate: true) }
            }
    }
}

private struct SyncStatus: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator

    var body: some View {
        if let issue = cloud.issue { Text(issue).font(.subheadline) }
        if model.state.syncEnabled {
            Button(cloud.busy ? "Syncing…" : "Sync Now") { cloud.request() }
                .disabled(cloud.busy)
        }
        if !model.state.pendingChanges.isEmpty {
            Text("Changes pending · \(model.state.pendingChanges.count)").font(.footnote)
        }
        if let date = model.state.lastSync {
            HStack {
                Text("Last synced")
                Text(date, style: .relative)
                Text("ago")
            }
            .font(.footnote)
            .foregroundStyle(Color.milkSecondary)
        }
    }
}

struct SharingRows: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    @State private var contact = ""
    @State private var url = ""
    @State private var removing = false
    @State private var inviting = false
    @State private var recovering = false
    @State private var invitingFromOffline = false
    private var participant: Bool { model.state.binding?.shared == true }

    var body: some View {
        if let person = cloud.partner {
            Label(person.accepted ? "Connected to \(person.name ?? "your partner")" : "Invitation pending",
                  systemImage: "person.2.fill")
        }
        if participant || cloud.partner != nil {
            SyncStatus(model: model, cloud: cloud)
            DisclosureGroup("Manage Sharing") {
                if let link = cloud.partner?.url {
                    ShareLink(item: link) { Label("Send private invitation", systemImage: "square.and.arrow.up") }
                }
                Button(participant ? "Leave Sharing" : "Remove Partner", role: .destructive) { removing = true }
                    .disabled(cloud.busy)
                    .confirmationDialog(participant ? "Leave shared history?" : "End sharing?",
                                        isPresented: $removing, titleVisibility: .visible) {
                        Button(participant ? "Leave Sharing" : "Remove Partner", role: .destructive) {
                            cloud.stopSharing()
                        }
                    } message: {
                        Text(participant
                             ? "Shared feeds will disappear from this phone. Your earlier history returns. Unsent changes are held separately for a future rejoin. The owner keeps the shared history."
                             : "Your history stays. Your partner loses access when their phone detects removal. Their unsent changes will be set aside. Existing exports can’t be recalled.")
                    }
            }
        } else {
            Text("Share feeding history").font(.headline)
            Text("Connect your partner so either of you can record a feed and see when your baby was last fed.")
                .font(.subheadline)
            DisclosureGroup("Invite Partner") {
                if !model.state.syncEnabled {
                    Button("Enable iCloud sync first") { invitingFromOffline = true }
                        .confirmationDialog("Sync all fictional history with this Apple Account?",
                                            isPresented: $invitingFromOffline, titleVisibility: .visible) {
                            Button("Enable sync") { cloud.enable(snapshot: model.state) }
                        } message: {
                            Text("Any partner already connected there can read and change these feeds. Use fictional data only.")
                        }
                } else {
                    TextField("Partner’s Apple Account email or phone", text: $contact)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Create private invitation") { inviting = true }
                        .disabled(contact.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .confirmationDialog("Invite \(contact)?", isPresented: $inviting, titleVisibility: .visible) {
                            Button("Invite Partner") {
                                cloud.invite(contact)
                                contact = ""
                            }
                        } message: {
                            Text("Apple will look up this address. This person can view, edit and delete all current and future fictional feeds, including active timers. Send the private link from Manage Sharing.")
                        }
                }
            }
            .disabled(!cloud.configured || cloud.busy)
            DisclosureGroup("Join Partner") {
                Text("Open your partner’s private iCloud invitation, or paste its link below.")
                    .font(.footnote)
                TextField("iCloud invitation link", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Review invitation") { cloud.openLink(url); url = "" }
                    .disabled(url.isEmpty)
                Button("Reconnect to an accepted share") { recovering = true }
                    .sheet(isPresented: $recovering) { JoinReview(model: model, cloud: cloud, metadata: nil) }
            }
            .disabled(!cloud.configured || cloud.busy)
        }
    }
}

struct InvitationPresenter: ViewModifier {
    @ObservedObject var model: TrackerModel
    @ObservedObject private var inbox = InvitationInbox.shared

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(
            get: { inbox.pending != nil },
            set: { if !$0 { inbox.pending = nil } }
        )) {
            if let metadata = inbox.pending { JoinReview(model: model, cloud: model.cloud, metadata: metadata) }
        }
    }
}

private struct JoinReview: View {
    @ObservedObject var model: TrackerModel
    @ObservedObject var cloud: CloudCoordinator
    let metadata: CKShare.Metadata?
    @Environment(\.dismiss) private var dismiss
    @State private var include = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Shared history") {
                    if let name = metadata?.ownerIdentity.nameComponents {
                        Text("From \(PersonNameComponentsFormatter.localizedString(from: name, style: .default))")
                    }
                    Text("Both parents can see, change and delete all shared feeds, including sides, times and running sessions. Each phone keeps its own reminders and Lock Screen preferences.")
                    Text("Use fictional feeds only. Sync is enabled when you join. Unsent changes from this same share resume.")
                }
                if model.state.active != nil {
                    Text("Finish the current feed before joining.")
                } else if !model.state.feeds.isEmpty && model.state.binding?.shared != true {
                    Section("Your existing history") {
                        Text("Your own history will be kept separately on this iPhone and will return when you leave. Your private sync will pause.")
                        Toggle("Also copy my \(model.state.feeds.count) completed feeds to the shared history", isOn: $include)
                        if include { Text("These copies remain with the owner even after you leave.") }
                    }
                }
                Button(metadata == nil ? "Reconnect" : "Accept invitation") {
                    cloud.join(metadata, snapshot: model.state, includeLocal: include)
                    dismiss()
                }
                .disabled(cloud.busy || !cloud.configured || model.state.active != nil)
            }
            .navigationTitle("Join Partner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}
#endif
