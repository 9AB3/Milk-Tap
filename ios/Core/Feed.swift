import Foundation

enum Side: String, Codable, CaseIterable, Sendable {
    case left, right

    var opposite: Side { self == .left ? .right : .left }
}

struct Segment: Codable, Equatable, Sendable {
    var side: Side
    var start: Date
    var end: Date

    var duration: TimeInterval { end.timeIntervalSince(start) }

    static func validDate(_ date: Date) -> Bool {
        (0.0...253_402_300_799_999.0).contains((date.timeIntervalSince1970 * 1000).rounded())
    }
}

struct Feed: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var segments: [Segment]

    init(id: UUID = UUID(), segments: [Segment]) {
        self.id = id
        self.segments = segments
    }

    // Only drafts can be empty. Validation runs before saving and when loading.
    var start: Date { segments.first?.start ?? .distantPast }
    var end: Date { segments.last?.end ?? .distantPast }
    var lastSide: Side { segments.last?.side ?? .left }
    var duration: TimeInterval { end.timeIntervalSince(start) }

    func duration(on side: Side) -> TimeInterval {
        segments.reduce(0) { sum, segment in
            sum + (segment.side == side ? segment.duration : 0)
        }
    }

    func validate() throws {
        guard segments.count <= 256 else { throw TrackerError.tooManySegments }
        guard !segments.isEmpty else { throw TrackerError.invalidSegments }
        var previous: Segment?
        for segment in segments {
            if let previous {
                guard segment.start == previous.end, segment.side == previous.side.opposite else {
                    throw TrackerError.invalidSegments
                }
            }
            // The wire format stores millisecond timestamps. Don't allow a
            // boundary to collapse on export, even for a very rapid double tap.
            guard Segment.validDate(segment.start), Segment.validDate(segment.end),
                  (segment.start.timeIntervalSince1970 * 1000).rounded() <
                  (segment.end.timeIntervalSince1970 * 1000).rounded() else {
                throw TrackerError.invalidDuration
            }
            previous = segment
        }
    }
}

struct ActiveFeed: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    private(set) var revision: UUID
    private(set) var segments: [Segment]
    private(set) var side: Side
    private(set) var sideStart: Date

    var start: Date { segments.first?.start ?? sideStart }

    init(side: Side, start: Date) {
        id = UUID()
        revision = UUID()
        segments = []
        self.side = side
        sideStart = start
    }

    func validate() throws {
        guard segments.count < 256 else { throw TrackerError.tooManySegments }
        guard Segment.validDate(sideStart) else { throw TrackerError.invalidDuration }
        if let last = segments.last {
            try Feed(id: id, segments: segments).validate()
            guard last.end == sideStart, last.side == side.opposite else { throw TrackerError.invalidSegments }
        }
    }

    func completed(at now: Date) throws -> Feed {
        let final = Segment(side: side, start: sideStart, end: now)
        let feed = Feed(id: id, segments: segments + [final])
        try feed.validate()
        return feed
    }

    mutating func switchSide(at now: Date) throws {
        guard segments.count < 255 else { throw TrackerError.tooManySegments }
        segments = try completed(at: now).segments
        side = side.opposite
        sideStart = now
        revision = UUID()
    }
}
