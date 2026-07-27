import Darwin
import Foundation

/// Monotonic time source used by the engine. Injectable so tests can run a whole session
/// in microseconds without real sleeping.
public protocol MonotonicClock: AnyObject {
    /// Seconds since an arbitrary fixed origin. Never goes backwards, unaffected by
    /// wall-clock adjustments.
    func now() -> TimeInterval

    /// Blocks until `deadline`, waking early if `shouldAbort` starts returning true.
    /// Returns `false` if it woke because of the abort check.
    func wait(until deadline: TimeInterval, shouldAbort: () -> Bool) -> Bool
}

/// Production clock backed by `CLOCK_UPTIME_RAW` (monotonic, excludes system sleep).
///
/// Waiting is a coarse sleep in short slices — so a stop request is honored promptly even at
/// one click per 20 seconds — followed by a brief spin for the final fraction of a millisecond,
/// which is what keeps high click rates from drifting.
public final class SystemClock: MonotonicClock {
    /// Longest single sleep; bounds how long a stop request can wait to be noticed.
    private let maxSliceSeconds: TimeInterval = 0.02
    /// Below this remaining time, busy-wait instead of sleeping — `nanosleep` routinely
    /// overshoots by more than this.
    private let spinThresholdSeconds: TimeInterval = 0.0004

    public init() {}

    public func now() -> TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    public func wait(until deadline: TimeInterval, shouldAbort: () -> Bool) -> Bool {
        while true {
            if shouldAbort() { return false }
            let remaining = deadline - now()
            if remaining <= 0 { return true }

            if remaining <= spinThresholdSeconds {
                while now() < deadline {
                    if shouldAbort() { return false }
                }
                return true
            }

            let slice = min(remaining - spinThresholdSeconds, maxSliceSeconds)
            var request = timespec(
                tv_sec: Int(slice),
                tv_nsec: Int((slice - Double(Int(slice))) * 1_000_000_000)
            )
            var remainder = timespec()
            nanosleep(&request, &remainder)
        }
    }
}
