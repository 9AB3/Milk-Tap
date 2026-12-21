#if DEBUG && targetEnvironment(simulator)
import Foundation

enum DemoHistory {
    /// Used only by the screenshot job with a new temporary UI test container.
    static func populate(_ store: TrackerStore) throws {
        let now = Date()
        try store.update { state in
            guard state == TrackerState() else { return }
            for (minutesAgo, first, second) in [(107, 8, 7), (258, 12, 0), (433, 9, 6), (604, 8, 0)] {
                let start = now.addingTimeInterval(Double(-minutesAgo * 60))
                let boundary = start.addingTimeInterval(Double(first * 60))
                var segments = [Segment(side: second > 0 ? .left : .right, start: start, end: boundary)]
                if second > 0 {
                    segments.append(Segment(side: .right, start: boundary,
                                            end: boundary.addingTimeInterval(Double(second * 60))))
                }
                try state.apply(.save(Feed(segments: segments)))
            }
        }
    }
}
#endif
