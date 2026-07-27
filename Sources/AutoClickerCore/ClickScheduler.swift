import Foundation

/// Small, seedable PRNG so jitter is reproducible in tests without pulling in a dependency.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { self.state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Computes *when* each click should fire.
///
/// Deadlines accumulate from a fixed origin rather than from "now + interval" after each click,
/// so the per-click cost of posting an event doesn't slowly stretch the effective rate. If the
/// scheduler falls more than one interval behind (the app was suspended, the machine was busy),
/// it resynchronizes to the present instead of firing a catch-up burst.
public struct ClickScheduler {
    public let interval: TimeInterval
    public let jitterFraction: Double

    private var rng: any RandomNumberGenerator
    private(set) public var nextDeadline: TimeInterval

    public init(
        interval: TimeInterval,
        jitterFraction: Double,
        startTime: TimeInterval,
        rng: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.interval = max(interval, 0.0001)
        self.jitterFraction = min(max(jitterFraction, 0), 0.9)
        self.rng = rng
        self.nextDeadline = startTime
    }

    /// Nominal interval perturbed by the configured jitter.
    private mutating func sampledInterval() -> TimeInterval {
        guard jitterFraction > 0 else { return interval }
        let spread = interval * jitterFraction
        let offset = Double.random(in: -spread...spread, using: &rng)
        // Never let jitter collapse the gap to zero or invert it.
        return max(interval - spread * 0.999, interval + offset)
    }

    /// Advances to the next deadline. Returns the deadline the caller should wait for.
    ///
    /// - Parameter now: the current time on the same clock as `startTime`.
    @discardableResult
    public mutating func advance(now: TimeInterval) -> TimeInterval {
        nextDeadline += sampledInterval()
        if nextDeadline < now - interval {
            // Fell far behind (sleep, heavy load). Restart the cadence from the present
            // rather than emitting a burst of overdue clicks.
            nextDeadline = now + sampledInterval()
        }
        return nextDeadline
    }
}

/// Tracks progress of a run and decides when it should end.
public struct RunProgress: Equatable, Sendable {
    public private(set) var ticks: Int = 0
    public private(set) var clicks: Int = 0
    public let startTime: TimeInterval

    public init(startTime: TimeInterval) { self.startTime = startTime }

    public mutating func record(clicksEmitted: Int) {
        ticks += 1
        clicks += clicksEmitted
    }

    public func elapsed(now: TimeInterval) -> TimeInterval { max(0, now - startTime) }

    /// Measured rate, useful as a sanity readout in the UI.
    public func actualClicksPerSecond(now: TimeInterval) -> Double {
        let seconds = elapsed(now: now)
        guard seconds > 0 else { return 0 }
        return Double(clicks) / seconds
    }

    /// Whether the run has satisfied its stop condition.
    public func isFinished(_ condition: StopCondition, now: TimeInterval) -> Bool {
        switch condition {
        case .never:
            return false
        case let .afterClicks(limit):
            return clicks >= limit
        case let .afterDuration(seconds):
            return elapsed(now: now) >= seconds
        }
    }

    /// Clicks still allowed before a click-count limit is reached; `nil` when unlimited.
    public func remainingClicks(_ condition: StopCondition) -> Int? {
        guard case let .afterClicks(limit) = condition else { return nil }
        return max(0, limit - clicks)
    }
}
