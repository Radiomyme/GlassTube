import Foundation

/// Lets waiting requests start one at a time, at most one per `interval`, in the order they came.
/// Timed on the monotonic clock: a wall clock set back would hold every request for as long.
public struct RequestPacer<ID: Hashable & Sendable>: Sendable {
    public enum Turn: Equatable, Sendable {
        case start(ID)
        case wait(Duration)
        case idle
    }

    public let interval: Duration
    private var waiting: [ID] = []
    private var lastStart: ContinuousClock.Instant?

    public init(interval: Duration) {
        self.interval = interval
    }

    public mutating func add(_ id: ID) {
        waiting.append(id)
    }

    /// Drops a request that no longer waits (cancelled), so it takes no turn.
    public mutating func remove(_ id: ID) {
        waiting.removeAll { $0 == id }
    }

    public mutating func next(now: ContinuousClock.Instant) -> Turn {
        guard let first = waiting.first else { return .idle }
        if let lastStart, now - lastStart < interval {
            return .wait(interval - (now - lastStart))
        }
        waiting.removeFirst()
        lastStart = now
        return .start(first)
    }
}
