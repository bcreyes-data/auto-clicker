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

/// Records every click instead of touching the real cursor.
final class FakeEmitter: ClickEmitting, @unchecked Sendable {
    struct Emission: Equatable {
        let point: CGPoint
        let button: MouseButton
        let clickCount: Int
    }

    private let lock = NSLock()
    private var _emissions: [Emission] = []
    private var _cursor: CGPoint

    init(cursor: CGPoint = CGPoint(x: 10, y: 20)) { self._cursor = cursor }

    var emissions: [Emission] {
        lock.lock(); defer { lock.unlock() }
        return _emissions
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
        lock.lock()
        _emissions.append(Emission(point: point, button: button, clickCount: clickCount))
        lock.unlock()
    }
}
