import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// App and widget open the same file inside the App Group. The lock is on a
/// separate inode because each successful commit replaces the data file.
struct TrackerStore: Sendable {
    private struct Snapshot: Codable {
        let version: Int
        let state: TrackerState
    }

    let fileURL: URL

    func read() throws -> TrackerState {
        try withLock { try load() }
    }

    /// Keep this synchronous transaction short. Never make network requests or
    /// call back into the store from the closure.
    @discardableResult
    func update(_ body: (inout TrackerState) throws -> Void) throws -> TrackerState {
        try withLock {
            let before = try load()
            var state = before
            try body(&state)
            guard state != before else { return before }
            try state.validate()
            try write(state)
            return state
        }
    }

    private func withLock<T>(_ work: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let fd = open(fileURL.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw TrackerError.storageUnavailable }
        defer { _ = close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            if errno != EINTR { throw TrackerError.storageUnavailable }
        }
        defer { _ = flock(fd, LOCK_UN) }
        return try work()
    }

    private func load() throws -> TrackerState {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            // Protected, unreadable or malformed files must never be mistaken for
            // first launch, even when accessed from a locked device.
            return TrackerState()
        }
        guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.version == 1 else {
            throw TrackerError.unreadableRecords
        }
        try snapshot.state.validate()
        return snapshot.state
    }

    private func write(_ state: TrackerState) throws {
        let data = try JSONEncoder().encode(Snapshot(version: 1, state: state))
        var staging = fileURL.appendingPathExtension("new")
        defer { try? FileManager.default.removeItem(at: staging) }
        #if os(iOS)
        // Widget timelines need read access after first unlock. Uploads are
        // opt-in, so also keep the local history out of iCloud device backups.
        try data.write(to: staging, options: .completeFileProtectionUntilFirstUserAuthentication)
        var metadata = URLResourceValues()
        metadata.isExcludedFromBackup = true
        try staging.setResourceValues(metadata)
        #else
        try data.write(to: staging)
        #endif
        let handle = try FileHandle(forWritingTo: staging)
        defer { try? handle.close() }
        try handle.synchronize()
        guard rename(staging.path, fileURL.path) == 0 else { throw TrackerError.storageUnavailable }
    }
}
