import Foundation

enum Side: String, Codable, CaseIterable, Sendable {
    case left, right

    var opposite: Side { self == .left ? .right : .left }
}

struct Segment: Codable, Equatable, Sendable {
    var side: Side
    var start: Date
    var end: Date

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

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
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }

    /// All intervals use absolute instants, independent of calendars and clock changes.
    func elapsed(sinceStartAt now: Date) -> TimeInterval { max(0, now.timeIntervalSince(start)) }

    func interval(since earlier: Feed) -> TimeInterval { earlier.elapsed(sinceStartAt: start) }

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
            // Keep adjacent boundaries distinct even in millisecond exports.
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

    func elapsed(at now: Date) -> TimeInterval { max(0, now.timeIntervalSince(start)) }

    private func accumulated(on side: Side) -> TimeInterval {
        Feed(id: id, segments: segments).duration(on: side)
    }

    func duration(on side: Side, at now: Date) -> TimeInterval {
        accumulated(on: side) + (side == self.side ? max(0, now.timeIntervalSince(sideStart)) : 0)
    }

    /// Only the current side ticks. Render the other side as a fixed duration.
    func timerStart(on side: Side) -> Date {
        sideStart.addingTimeInterval(-accumulated(on: side))
    }

    init(side: Side, start: Date) {
        id = UUID()
        revision = UUID()
        segments = []
        self.side = side
        sideStart = start
    }

    init(sample: SampleRecipe) {
        id = SampleClock.identifier(day: sample.day)
        revision = SampleClock.identifier(day: sample.day)
        segments = []
        side = sample.first
        sideStart = sample.start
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
        revision = SampleClock.day(of: id).map(SampleClock.identifier) ?? UUID()
    }
}
