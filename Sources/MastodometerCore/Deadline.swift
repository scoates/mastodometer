import Foundation

/// A point in time after which no new upstream requests are started.
public struct Deadline: Sendable {
    public let instant: ContinuousClock.Instant

    public init(after duration: Duration) {
        self.instant = ContinuousClock.now.advanced(by: duration)
    }

    public init(instant: ContinuousClock.Instant) {
        self.instant = instant
    }

    public var remaining: Duration {
        max(.zero, ContinuousClock.now.duration(to: instant))
    }

    public var hasPassed: Bool {
        ContinuousClock.now >= instant
    }
}
