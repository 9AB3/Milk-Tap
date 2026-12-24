import SwiftUI
import UniformTypeIdentifiers

private struct EncryptedDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let bytes: Data

    init(_ bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw ProtectedHistory.Failure.cannotRead }
        self.bytes = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct ArchiveTransfer: View {
    enum Mode { case export, restore }

    private struct Review {
        let feeds: [Feed]
        let additions: Int
        let revision: UUID
        let binding: SyncBinding?
    }

    @ObservedObject var model: TrackerModel
    let mode: Mode
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var busy = false
    @State private var choosingFile = false
    @State private var savingFile = false
    @State private var document: EncryptedDocument?
    @State private var review: Review?
    @State private var problem: String?
    @State private var summary: String?

    var body: some View {
        Form {
            if let summary {
                Section {
                    Label(summary, systemImage: "checkmark.circle")
                    Button("Done") { dismiss() }
                }
                .listRowBackground(Color.milkSurface)
            } else if let review {
                preview(review)
            } else {
                if mode == .export { exportFields } else { importFields }
                if busy { ProgressView("Preparing history") }
            }
        }
        .disabled(busy)
        .scrollContentBackground(.hidden)
        .background(Color.milkBackground)
        .navigationTitle(mode == .export ? "Export history" : "Import history")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(isPresented: $savingFile, document: document, contentType: .json,
                      defaultFilename: "Milk Tap History") { result in
            document = nil
            switch result {
            case .success: summary = "Saved an encrypted copy. Keep the file and passphrase safe."
            case .failure: problem = "Couldn’t save the file. Check the destination and available storage."
            }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
            switch result {
            case let .success(url): readFile(url)
            case .failure: problem = ProtectedHistory.Failure.cannotRead.localizedDescription
            }
        }
        .alert("Milk Tap", isPresented: Binding(
            get: { problem != nil }, set: { if !$0 { problem = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
        .onChange(of: model.state.binding) {
            savingFile = false
            choosingFile = false
            document = nil
            review = nil
            dismiss()
        }
    }

    private var exportFields: some View {
        Section {
            SecureField("New passphrase", text: $password)
                .textContentType(.newPassword)
                .accessibilityIdentifier("export.password")
            SecureField("Repeat passphrase", text: $confirmation)
                .textContentType(.newPassword)
                .accessibilityIdentifier("export.confirm")
            Button("Encrypt and choose location", action: exportFile)
                .disabled(password.count < 12 || password != confirmation || model.state.feeds.isEmpty)
                .accessibilityIdentifier("export.encrypt")
        } header: {
            Text("Protect your copy")
        } footer: {
            VStack(alignment: .leading, spacing: 12) {
                Text("Use at least 12 characters. Keep the passphrase separately. Milk Tap can’t recover it.")
                if !confirmation.isEmpty && confirmation != password {
                    Text("The passphrases don’t match.").foregroundStyle(Color.milkBerry)
                }
                Text(SharedTracker.isCloudLab
                     ? "The file includes completed shared test feeds. Get your partner’s permission first."
                     : "This file contains sensitive times and sides from all completed feeds in the current history. Get your partner’s permission before exporting shared feeds.")
                Text("Choose On My iPhone or secure local storage. Keep health information out of iCloud Drive.")
            }
        }
        .listRowBackground(Color.milkSurface)
    }

    @ViewBuilder
    private var importFields: some View {
        Section {
            Button(document == nil ? "Choose a file" : "Choose a different file", systemImage: "folder") {
                choosingFile = true
            }
            .accessibilityIdentifier("import.choose")
            if document != nil {
                SecureField("File passphrase", text: $password).textContentType(.password)
                Button("Review history", action: unlockFile).disabled(password.isEmpty)
            }
        } footer: {
            Text("Choose a protected Milk Tap JSON file. You’ll review the contents before adding feeds.")
        }
        .listRowBackground(Color.milkSurface)
    }

    @ViewBuilder
    private func preview(_ review: Review) -> some View {
        Section("Review history") {
            LabeledContent("In file", value: review.feeds.count.formatted())
            LabeledContent("New feeds", value: review.additions.formatted())
            LabeledContent("Skipped", value: (review.feeds.count - review.additions).formatted())
            if let start = review.feeds.map(\.start).min(), let end = review.feeds.map(\.end).max() {
                LabeledContent("From", value: start.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("To", value: end.formatted(date: .abbreviated, time: .shortened))
            }
            Text("Existing feeds and their edits stay intact. Duplicate and previously deleted entries are skipped.")
                .font(.footnote)
                .foregroundStyle(Color.milkSecondary)
            if review.binding != nil || SharedTracker.isCloudLab {
                Text(SharedTracker.isCloudLab
                     ? "Imported feeds can sync with a connected partner. Only import fictional test data here."
                     : "These feeds can sync to iCloud. Anyone connected to this history can see, edit, export and delete them, even after you leave. Only add feeds you have permission to share.")
                    .foregroundStyle(Color.milkBerry)
            }
            Button(review.binding == nil ? "Import new feeds" : "Import and allow sharing") {
                confirm(review)
            }
            .disabled(review.additions == 0)
            Button("Cancel", role: .cancel) { dismiss() }
        }
        .listRowBackground(Color.milkSurface)
    }

    private func confirm(_ review: Review) {
        guard review.revision == model.state.contentRevision && review.binding == model.state.binding else {
            self.review = nil
            problem = TrackerError.historyChanged.localizedDescription
            return
        }
        do {
            let saved = try model.importFeeds(review.feeds)
            self.review = nil
            summary = "Added \(saved) of \(review.feeds.count) feeds. Skipped \(review.feeds.count - saved). Existing history was preserved."
        } catch {
            problem = "Couldn’t import this history. Check your feeds and review the file again."
            self.review = nil
        }
    }

    // Keep decryption, key derivation and coordinated file reads off the main actor.
    private func prepare<T: Sendable>(_ work: @escaping @Sendable () throws -> T,
                                      then finish: @escaping (T) throws -> Void) {
        let scope = model.state.binding
        let revision = model.state.contentRevision
        busy = true
        Task {
            defer { busy = false }
            do {
                let value = try await Task.detached(priority: .userInitiated, operation: work).value
                guard model.state.binding == scope, model.state.contentRevision == revision else {
                    problem = TrackerError.historyChanged.localizedDescription
                    return
                }
                try finish(value)
            } catch let error as FeedArchive.Failure {
                problem = error.localizedDescription
            } catch let error as ProtectedHistory.Failure {
                problem = error.localizedDescription
            } catch {
                problem = "Couldn’t process this file. Check your storage and try again."
            }
        }
    }

    private func readFile(_ url: URL) {
        password = ""
        document = nil
        prepare({ try ProtectedHistory.read(url) }) { document = EncryptedDocument($0) }
    }

    private func exportFile() {
        let feeds = model.state.feeds
        let key = password
        password = ""
        confirmation = ""
        prepare({ try ProtectedHistory.seal(feeds, passphrase: key) }) { data in
            document = EncryptedDocument(data)
            savingFile = true
        }
    }

    private func unlockFile() {
        guard let bytes = document?.bytes else { return }
        let key = password
        password = ""
        prepare({ try ProtectedHistory.open(bytes, passphrase: key) }) { feeds in
            let additions = try model.state.newFeeds(in: feeds).count
            review = Review(feeds: feeds, additions: additions, revision: model.state.contentRevision,
                            binding: model.state.binding)
            document = nil
        }
    }
}
