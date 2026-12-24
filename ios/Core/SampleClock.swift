import Foundation

/// A scripted exercise. The virtual calendar is UTC, with one start at 02:00
/// on each successive sample day. No user-supplied timestamp enters it.
enum SampleClock {
    static let fileName = "sharing-samples-v1.json"
    static let zoneName = "MilkTapSamplesV1"
    static let switchInterval: TimeInterval = 600
    static let finalInterval: TimeInterval = 900

    static func start(day: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: Double(day) * 86_400 + 7200)
    }

    static func format(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0)
    }

    // App-defined UUIDv8 namespace. The MTS prefix and 24-bit exercise day
    // distinguish sample sessions and their complete mutation lineage from
    // ordinary records, including tombstones without any segments.
    static func identifier(day: Int) -> UUID {
        var bytes = UUID().uuid
        bytes.0 = 0x4d
        bytes.1 = 0x54
        bytes.2 = 0x53
        bytes.3 = UInt8(truncatingIfNeeded: day >> 16)
        bytes.4 = UInt8(truncatingIfNeeded: day >> 8)
        bytes.5 = UInt8(truncatingIfNeeded: day)
        bytes.6 = (bytes.6 & 0x0f) | 0x80
        return UUID(uuid: bytes)
    }

    static func day(of id: UUID) -> Int? {
        let bytes = id.uuid
        guard bytes.0 == 0x4d, bytes.1 == 0x54, bytes.2 == 0x53, bytes.6 >> 4 == 8 else { return nil }
        return Int(bytes.3) << 16 | Int(bytes.4) << 8 | Int(bytes.5)
    }
}

/// A closed set of generated examples. Decode only the recipe's known fields
/// and reconstruct the expected timeline when checking a record. A label or
/// filename alone can never make an existing personal feed eligible.
struct SampleRecipe: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable { case running, parked, stopped, deleted, discarded }

    let day: Int
    private(set) var first: Side
    private(set) var switches: Int
    private(set) var phase: Phase

    // Used only to animate the current scripted step on both phones. This is
    // generated from the system clock, never a supplied feed time. Discarded
    // as soon as the sample stops, is deleted or is discarded.
    private(set) var stepBegan: Date?

    init(day: Int, first: Side) throws {
        guard (0...1_000_000).contains(day) else { throw TrackerError.invalidSync }
        self.day = day
        self.first = first
        switches = 0
        phase = .running
        stepBegan = Self.tick()
    }

    private static func tick() -> Date {
        Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
    }

    var start: Date { SampleClock.start(day: day) }
    var stepStart: Date { start.addingTimeInterval(Double(switches) * SampleClock.switchInterval) }
    var finish: Date { stepStart.addingTimeInterval(SampleClock.finalInterval) }
    var timestamp: Date { phase == .stopped || phase == .deleted ? finish : stepStart }
    var nextDay: Int { day + 1 + Int(finish.timeIntervalSince(start) / 86_400) }

    private var currentSide: Side { switches.isMultiple(of: 2) ? first : first.opposite }

    private var completed: [Segment] {
        (0..<switches).map { index in
            let boundary = start.addingTimeInterval(Double(index) * SampleClock.switchInterval)
            return Segment(side: index.isMultiple(of: 2) ? first : first.opposite, start: boundary,
                           end: boundary.addingTimeInterval(SampleClock.switchInterval))
        }
    }

    func feed(id: UUID) -> Feed {
        Feed(id: id, segments: completed + [Segment(side: currentSide, start: stepStart, end: finish)])
    }

    func flipped() -> Self {
        var copy = self
        copy.first = first.opposite
        return copy
    }

    func updated(for value: SyncRecord.Value) -> Self {
        var copy = self
        switch value {
        case .active(let timer):
            copy.phase = .running
            if timer.segments.count != switches {
                copy.switches = timer.segments.count
                copy.stepBegan = Self.tick()
            }
        case .parked:
            copy.phase = .parked
        case .completed:
            copy.phase = .stopped
            copy.stepBegan = nil
        case .deleted:
            copy.phase = phase == .stopped ? .deleted : .discarded
            copy.stepBegan = nil
        }
        return copy
    }

    func validate(_ row: SyncRecord) throws {
        guard (0...1_000_000).contains(day), (0..<256).contains(switches),
              SampleClock.day(of: row.id) == day, row.modifiedAt == timestamp else {
            throw TrackerError.invalidSync
        }
        switch (phase, row.value) {
        case (.running, .active(let timer)), (.parked, .parked(let timer)):
            guard let stepBegan, Segment.validDate(stepBegan),
                  stepBegan.timeIntervalSince1970.rounded() == stepBegan.timeIntervalSince1970,
                  SampleClock.day(of: timer.revision) == day,
                  !timer.isPaused, timer.sideBreaks == nil,
                  timer.side == currentSide, timer.sideStart == stepStart,
                  timer.segments == completed else { throw TrackerError.invalidSync }
        case (.stopped, .completed(let feed)):
            guard stepBegan == nil, feed == self.feed(id: row.id) else { throw TrackerError.invalidSync }
        case (.deleted, .deleted), (.discarded, .deleted):
            guard stepBegan == nil else { throw TrackerError.invalidSync }
        default:
            throw TrackerError.invalidSync
        }
    }
}
