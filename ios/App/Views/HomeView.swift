import SwiftUI
import UIKit

struct HomeView: View {
    @ObservedObject var model: TrackerModel
    @Binding var route: AppRoute?
    @State private var editor: EditorRequest?
    @State private var savedEdit: HistoryChange?
    @State private var lastChange: HistoryChange?
    @State private var feedbackTrigger = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let feeds = model.statistics.completed
        NavigationStack {
            // Keep the controls outside the scroll view's accessibility tree.
            // They stay in the same fixed row when the summary scrolls or a
            // pause changes the number of actions.
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            FeedSummary(model: model) { route = .trends }
                                .id("summary")
                            SyncNotice(model: model)
                            historyHeader
                            HistoryList(feeds: feeds, edit: edit)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 16)
                    }
                    .onChange(of: model.state.active?.revision) {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            proxy.scrollTo("summary", anchor: .top)
                        }
                    }
                }
                bottomBar.fixedSize(horizontal: false, vertical: true)
            }
            .navigationDestination(item: $route) { destination in
                switch destination {
                case .trends:
                    FeedingTrends(model: model, edit: edit)
                        .safeAreaInset(edge: .bottom) {
                            if let lastChange, lastChange.isValid(in: model.state) {
                                undoBanner(lastChange).padding(.horizontal, 18)
                            }
                        }
                }
            }
            .background(Color.milkBackground)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Milk Tap")
                        .font(.system(.title, design: .rounded, weight: .black))
                        .tracking(-1)
                        .foregroundStyle(Color.milkInk)
                        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SettingsView(model: model)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .accessibilityIdentifier("home.settings")
                }
            }
        }
        .tint(.milkPurple)
        .sensoryFeedback(.impact(weight: .light), trigger: feedbackTrigger)
        .sheet(item: $editor, onDismiss: editorDismissed) { request in
            FeedEditor(original: request.original, feeds: model.statistics.completed) { result in
                save(result, request: request)
            }
        }
        .onChange(of: model.state.binding) {
            lastChange = nil
            savedEdit = nil
            editor = nil
        }
        .onChange(of: model.state.contentRevision) {
            if lastChange?.revision != model.state.contentRevision { lastChange = nil }
        }
        .task(id: lastChange?.revision) {
            guard let change = lastChange else { return }
            do { try await Task.sleep(until: change.deadline, clock: .continuous) }
            catch { return }
            if lastChange?.revision == change.revision { lastChange = nil }
        }
    }

    private func edit(_ feed: Feed) {
        editor = EditorRequest(original: feed, mutation: model.state.mutationID(for: feed.id),
                               binding: model.state.binding)
    }

    private var historyHeader: some View {
        HStack {
            Text("History")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .foregroundStyle(Color.milkInk)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                editor = EditorRequest(original: nil, mutation: nil, binding: model.state.binding)
            } label: {
                Label("Add feed", systemImage: "plus")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.milkTint, in: Capsule())
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("Add a missed feed")
            .accessibilityIdentifier("feed.add")
        }
        .padding(.top, 8)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if route == nil, let lastChange, lastChange.isValid(in: model.state) {
                undoBanner(lastChange)
            }
            HStack(spacing: 12) {
                if let active = model.state.active {
                    if active.isPaused {
                        control("Resume", symbol: "play.fill", color: .milkPurple,
                                hint: "Continue this feed on the \(active.side.rawValue)",
                                action: .resume(active.revision))
                    } else {
                        control("Switch", symbol: "arrow.triangle.2.circlepath", color: .milkPurple,
                                hint: "Continue this feed on the \(active.side.opposite.rawValue)",
                                action: .switchSide(active.revision))
                        control("Pause", symbol: "pause.fill", color: .milkInk,
                                hint: "Hold this timer without ending the feed",
                                action: .pause(active.revision))
                    }
                    control("Stop", symbol: "stop.fill", color: .milkBerry,
                            hint: active.isPaused ? "Save this feed up to the pause" : "End this feed and save it in history",
                            action: .stop(active.revision))
                } else {
                    control("Left", symbol: "arrow.left", color: .milkPurple,
                            hint: "Start feeding on the left", action: .start(.left))
                    control("Right", symbol: "arrow.right", color: .milkBerry,
                            hint: "Start feeding on the right", action: .start(.right))
                }
            }
            // Stop moves and changes width when Pause becomes Resume. Give each
            // layout fresh hit targets without resetting them on a side switch.
            .id(model.state.active?.isPaused)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.milkBackground)
        .overlay(alignment: .top) { Divider() }
    }

    private func control(_ title: String, symbol: String, color: Color, hint: String,
                         action: TrackerAction) -> some View {
        Button {
            let previous = model.state.active
            guard model.perform(action) else { return }
            feedbackTrigger.toggle()
            lastChange = nil
            if case .stop = action, let previous {
                remember(previous.id, before: nil, deleted: false)
            }
        } label: {
            // Keep one stable label and hit area per button. The three-action
            // row and accessibility sizes reserve the full width for text.
            HStack(spacing: 5) {
                if !typeSize.isAccessibilitySize && (model.state.active == nil || model.state.active?.isPaused == true) {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
                Text(title)
                    .lineLimit(1)
                    .allowsTightening(true)
                    .minimumScaleFactor(0.55)
            }
            .font(.system(.title3, design: .rounded, weight: .heavy))
            .foregroundStyle(Color.milkBackground)
            .padding(.horizontal, 8)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 68)
            .background(color, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(hint)
        .accessibilityIdentifier("feed.\(title.lowercased())")
    }

    private func undoBanner(_ change: HistoryChange) -> some View {
        HStack {
            Text(change.message)
                .font(.subheadline)
                .foregroundStyle(Color.milkInk)
            Spacer(minLength: 4)
            Button("Undo") {
                // A sync from another phone may have changed this feed since the save.
                guard change.isValid(in: model.state) else {
                    lastChange = nil
                    model.errorMessage = "This feed changed. Review the latest version in history."
                    return
                }
                let action = change.before.map(TrackerAction.save) ?? .delete(change.id)
                if model.perform(action) { lastChange = nil }
            }
            .fontWeight(.semibold)
            .frame(minHeight: 44)
            .accessibilityIdentifier("feed.undo")
            Button {
                lastChange = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Dismiss undo")
        }
        .padding(.leading, 16)
        .background(Color.milkTint, in: RoundedRectangle(cornerRadius: 16))
    }

    private func remember(_ id: UUID, before: Feed?, deleted: Bool) {
        let extended = voiceOver || typeSize.isAccessibilitySize || UIAccessibility.isSwitchControlRunning
        lastChange = HistoryChange(id: id, state: model.state, before: before, deleted: deleted,
                                   extended: extended)
    }

    private func save(_ feed: Feed?, request: EditorRequest) -> String? {
        guard let id = request.original?.id ?? feed?.id else { return "Select a feed." }
        guard model.state.binding == request.binding, model.state.mutationID(for: id) == request.mutation else {
            return "This feed changed. Close the editor and check the latest version in history."
        }
        guard model.perform(feed.map(TrackerAction.save) ?? .delete(id)) else {
            let error = model.errorMessage
            model.errorMessage = nil
            return error ?? "Unable to save this change. Try again."
        }
        // The edit is durable now. Avoid resizing both scroll views during
        // dismissal, and start the undo window when it actually becomes usable.
        savedEdit = HistoryChange(id: id, state: model.state, before: request.original,
                                  deleted: feed == nil, extended: false)
        feedbackTrigger.toggle()
        return nil
    }

    private func editorDismissed() {
        defer { savedEdit = nil }
        guard let change = savedEdit, change.matches(model.state) else { return }
        remember(change.id, before: change.before, deleted: change.deleted)
    }
}

private struct EditorRequest: Identifiable {
    let id = UUID()
    let original: Feed?
    let mutation: UUID?
    let binding: SyncBinding?
}

struct HistoryChange {
    let id: UUID
    let mutation: UUID?
    let before: Feed?
    let deleted: Bool
    let revision: UUID
    let deadline: ContinuousClock.Instant
    let binding: SyncBinding?

    init(id: UUID, state: TrackerState, before: Feed?, deleted: Bool, extended: Bool,
         now: ContinuousClock.Instant = .now) {
        self.id = id
        self.mutation = state.mutationID(for: id)
        self.before = before
        self.deleted = deleted
        self.revision = state.contentRevision
        self.binding = state.binding
        self.deadline = now.advanced(by: .seconds(extended ? 20 : 7))
    }

    func isValid(in state: TrackerState, now: ContinuousClock.Instant = .now) -> Bool {
        now < deadline && matches(state)
    }

    func matches(_ state: TrackerState) -> Bool {
        state.binding == binding && revision == state.contentRevision &&
            mutation != nil && state.mutationID(for: id) == mutation
    }

    var message: String {
        if deleted { return "Feed deleted" }
        return before == nil ? "Feed saved" : "Feed updated"
    }
}
