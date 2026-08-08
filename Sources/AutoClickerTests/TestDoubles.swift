import CoreGraphics
import Foundation

import AutoClickerCore

/// A clock that jumps straight to each deadline, so a run that would take minutes of wall
/// time completes in microseconds and tests stay deterministic.
final class VirtualClock: MonotonicClock {
    private let lock = NSLock()
    private var current: TimeInterval

    init(start: TimeInterval = 1000) { self.current = start }

    func now() -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func wait(until deadline: TimeInterval, shouldAbort: () -> Bool) -> Bool {
        if shouldAbort() { return false }
        lock.lock()
        current = max(current, deadline)
        lock.unlock()
        return true
    }
}

/// A clock that advances toward each deadline in fixed slices, consulting `shouldAbort` at
/// every slice — unlike `VirtualClock`, which only checks once and then jumps straight to the
/// deadline. Needed to test that a guard interrupts a wait mid-flight rather than only being
/// noticed once the wait would have ended anyway.
final class SlicedVirtualClock: MonotonicClock {
    private let lock = NSLock()
    private var current: TimeInterval
    private let sliceSeconds: TimeInterval

    init(start: TimeInterval = 1000, sliceSeconds: TimeInterval = 0.02) {
        self.current = start
        self.sliceSeconds = sliceSeconds
    }

    func now() -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func wait(until deadline: TimeInterval, shouldAbort: () -> Bool) -> Bool {
        while true {
            if shouldAbort() { return false }
            lock.lock()
            let reached = current >= deadline
            if !reached { current = min(current + sliceSeconds, deadline) }
            lock.unlock()
            if reached { return true }
        }
    }
}

/// Records every click instead of touching the real cursor.
final class FakeEmitter: ClickEmitting, @unchecked Sendable {
    struct Emission: Equatable {
        let point: CGPoint
        let button: MouseButton
        let clickCount: Int
    }

    /// One entry in the ordered move/click timeline, for tests that care about ordering.
    enum Action: Equatable {
        case move(CGPoint)
        case click(Emission)
    }

    private let lock = NSLock()
    private var _emissions: [Emission] = []
    private var _moves: [CGPoint] = []
    private var _actions: [Action] = []
    private var _cursor: CGPoint

    init(cursor: CGPoint = CGPoint(x: 10, y: 20)) { self._cursor = cursor }

    var emissions: [Emission] {
        lock.lock(); defer { lock.unlock() }
        return _emissions
    }

    var moves: [CGPoint] {
        lock.lock(); defer { lock.unlock() }
        return _moves
    }

    var actions: [Action] {
        lock.lock(); defer { lock.unlock() }
        return _actions
    }

    var totalClicks: Int {
        emissions.reduce(0) { $0 + $1.clickCount }
    }

    var cursor: CGPoint {
        get { lock.lock(); defer { lock.unlock() }; return _cursor }
        set { lock.lock(); _cursor = newValue; lock.unlock() }
    }

    func cursorLocation() -> CGPoint { cursor }

    func click(at point: CGPoint, button: MouseButton, clickCount: Int) {
        let emission = Emission(point: point, button: button, clickCount: clickCount)
        lock.lock()
        _emissions.append(emission)
        _actions.append(.click(emission))
        // A real click warps the pointer to its target as a side effect, same as `move`.
        _cursor = point
        lock.unlock()
    }

    func move(to point: CGPoint) {
        lock.lock()
        _moves.append(point)
        _actions.append(.move(point))
        _cursor = point
        lock.unlock()
    }
}
