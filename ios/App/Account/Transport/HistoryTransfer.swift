import Foundation

struct HistoryTransfer: Sendable {
    struct Result: Sendable {
        let changed: Bool
        let conflict: Bool
        let more: Bool
    }

    enum Failure: Error {
        case differentAccount
    }

    let store: TrackerStore
    let api: any CloudService

    /// Never hold the app group lock during a network call. A widget may have
    /// completed another feed while the server was processing this request.
    func exchange(accountID: String, token: String) async throws -> Result {
        let snapshot = try store.read()
        guard snapshot.accountID == accountID else { throw Failure.differentAccount }
        let submitted = Array(snapshot.pendingChanges.prefix(100))
        try Task.checkCancellation()
        let records = try await api.sync(submitted, token: token)
        var conflict = false
        var changed = false
        let merged = try store.update { state in
            try Task.checkCancellation()
            guard state.accountID == accountID else { throw Failure.differentAccount }
            let before = state
            conflict = try state.merge(records, submitted: submitted)
            changed = state != before
        }
        return Result(changed: changed, conflict: conflict, more: !merged.pendingChanges.isEmpty)
    }
}
