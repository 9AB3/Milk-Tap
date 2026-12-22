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
    let samples: Bool

    init(fileURL: URL, samples: Bool = false) {
        self.fileURL = fileURL
        self.samples = samples
    }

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
            guard state.isSample == samples else { throw TrackerError.invalidSync }
            guard state != before else { return before }
            try state.validate()
            try write(state)
            return state
        }
    }

    private func withLock<T>(_ work: () throws -> T) throws -> T {
        guard (fileURL.lastPathComponent == SampleClock.fileName) == samples else {
            throw TrackerError.invalidSync
        }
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
            return TrackerState(samples: samples)
        }
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        switch try? decoder.decode(Header.self, from: data).version {
        case 1:
            // Runs once under the same lock as every writer, including an
            // extension's first read after upgrading. Validate before replacing.
            guard !samples, let state = try? TrackerState.migrate(data) else { throw TrackerError.unreadableRecords }
            try write(state)
            return state
        case 2:
            guard let snapshot = try? decoder.decode(Snapshot.self, from: data) else {
                throw TrackerError.unreadableRecords
            }
            guard snapshot.state.isSample == samples else { throw TrackerError.invalidSync }
            try snapshot.state.validate()
            return snapshot.state
        default:
            throw TrackerError.unreadableRecords
        }
    }

    private func write(_ state: TrackerState) throws {
        let data = try JSONEncoder().encode(Snapshot(version: 2, state: state))
        var staging = fileURL.appendingPathExtension("new")
        defer { _ = unlink(staging.path) }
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
