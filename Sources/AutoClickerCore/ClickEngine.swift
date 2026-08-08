import CoreGraphics
import Foundation

/// Why a run ended.
public enum StopReason: Equatable, Sendable {
    /// The user pressed Stop or the hotkey.
    case userRequested
    /// The configured stop condition was reached.
    case completed
    /// The safety guard fired (pointer parked in a screen corner).
    case safetyGuard
    /// The pointer drifted away from a fixed target, meaning the user grabbed the mouse.
    case pointerMoved
}

/// Snapshot of a run, published to the UI.
public struct RunStatus: Equatable, Sendable {
    public var isRunning: Bool = false
    public var clicks: Int = 0
    public var elapsed: TimeInterval = 0
    public var measuredClicksPerSecond: Double = 0
    public var lastStopReason: StopReason?

    public init() {}
}

/// Drives a click run on a dedicated high-priority thread.
///
/// Everything mutable is behind `lock`; the public API is safe to call from any thread, and
/// callbacks are delivered on `callbackQueue` (main by default).
public final class ClickEngine: @unchecked Sendable {
    public typealias SafetyGuard = @Sendable (CGPoint) -> Bool

    /// How far the pointer may drift from a fixed target, in points, before a run is treated
    /// as the user having grabbed the mouse. See `pointerMoved`.
    private static let pointerDriftThreshold: CGFloat = 12

    private let emitter: ClickEmitting
    private let clock: MonotonicClock
    private let callbackQueue: DispatchQueue
    private let makeRNG: @Sendable () -> any RandomNumberGenerator

    /// How often status is pushed to the UI while running.
    private let statusInterval: TimeInterval = 0.1

    private let lock = NSLock()
    private var stopRequested = false
    private var running = false
    private var worker: Thread?
    private var status = RunStatus()

    /// Called with a fresh snapshot roughly ten times a second while running.
    public var onStatusChange: ((RunStatus) -> Void)?
    /// Called once when a run ends, for any reason.
    public var onStop: ((StopReason) -> Void)?

    public init(
        emitter: ClickEmitting,
        clock: MonotonicClock = SystemClock(),
        callbackQueue: DispatchQueue = .main,
        makeRNG: @escaping @Sendable () -> any RandomNumberGenerator = { SystemRandomNumberGenerator() }
    ) {
        self.emitter = emitter
        self.clock = clock
        self.callbackQueue = callbackQueue
        self.makeRNG = makeRNG
    }

    public var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    public var currentStatus: RunStatus {
        lock.lock(); defer { lock.unlock() }
        return status
    }

    /// Starts a run. No-op (returns `false`) if one is already in flight.
    ///
    /// `stopIfPointerMoves` only has an effect when `settings.target` is `.fixed` — each click
    /// warps the pointer back to the target, so at high rates the corner guard becomes
    /// physically unreachable; this catches the same "user is fighting the app" case by
    /// comparing the pointer to the target directly instead.
    @discardableResult
    public func start(
        settings: ClickSettings,
        safetyGuard: SafetyGuard? = nil,
        stopIfPointerMoves: Bool = false
    ) -> Bool {
        lock.lock()
        if running {
            lock.unlock()
            return false
        }
        running = true
        stopRequested = false
        status = RunStatus()
        status.isRunning = true
        lock.unlock()

        publish(status: currentStatus)

        let thread = Thread { [weak self] in
            self?.runLoop(
                settings: settings,
                safetyGuard: safetyGuard,
                stopIfPointerMoves: stopIfPointerMoves
            )
        }
        thread.name = "com.crosbybi.autoclicker.engine"
        thread.qualityOfService = .userInteractive
        // Small stack: the loop is flat and allocates nothing per iteration.
        thread.stackSize = 512 * 1024

        lock.lock()
        worker = thread
        lock.unlock()

        thread.start()
        return true
    }

    /// Requests a stop. Returns immediately; `onStop` fires once the worker unwinds.
    public func stop() {
        lock.lock()
        guard running else {
            lock.unlock()
            return
        }
        stopRequested = true
        lock.unlock()
    }

    /// Starts if idle, stops if running. Returns whether a run is now starting.
    @discardableResult
    public func toggle(
        settings: ClickSettings,
        safetyGuard: SafetyGuard? = nil,
        stopIfPointerMoves: Bool = false
    ) -> Bool {
        if isRunning {
            stop()
            return false
        }
        return start(settings: settings, safetyGuard: safetyGuard, stopIfPointerMoves: stopIfPointerMoves)
    }

    // MARK: - Worker

    private func runLoop(settings: ClickSettings, safetyGuard: SafetyGuard?, stopIfPointerMoves: Bool) {
        let startTime = clock.now()
        var scheduler = ClickScheduler(
            interval: settings.interval,
            jitterFraction: settings.jitterFraction,
            startTime: startTime,
            rng: makeRNG()
        )
        var progress = RunProgress(startTime: startTime)

        let hardEnd: TimeInterval?
        if case let .afterDuration(seconds) = settings.stopCondition {
            hardEnd = startTime + seconds
        } else {
            hardEnd = nil
        }

        // The first click fires immediately, so pressing Start feels instantaneous.
        var deadline = startTime
        var lastPublish = startTime
        var reason = StopReason.completed

        // Runs entirely on this worker thread, so no lock is needed: `clock.wait` calls this
        // inline, never concurrently. Checking the guard here — not just after `wait` returns —
        // is what makes the corner stop respond within a slice instead of within a whole tick,
        // which at the slowest configured rate (0.05/s) is a 20-second gap. See D1.
        let fixedTarget = settings.target.fixedPoint
        // The pointer may start anywhere before the run's first move-to-target — that is not
        // drift, it just hasn't arrived yet. Only compare once the engine has placed it there.
        var hasPlacedPointer = false
        func hasDrifted(_ cursor: CGPoint) -> Bool {
            guard stopIfPointerMoves, hasPlacedPointer, let fixedTarget else { return false }
            let dx = cursor.x - fixedTarget.x
            let dy = cursor.y - fixedTarget.y
            let threshold = Self.pointerDriftThreshold
            return dx * dx + dy * dy > threshold * threshold
        }

        var abortReason: StopReason?
        func combinedAbort() -> Bool {
            if isStopRequested {
                abortReason = .userRequested
                return true
            }
            let cursor = emitter.cursorLocation()
            if let safetyGuard, safetyGuard(cursor) {
                abortReason = .safetyGuard
                return true
            }
            if hasDrifted(cursor) {
                abortReason = .pointerMoved
                return true
            }
            return false
        }

        loop: while true {
            abortReason = nil
            let arrived = clock.wait(until: deadline, shouldAbort: combinedAbort)
            if !arrived {
                reason = abortReason ?? .userRequested
                break loop
            }

            var now = clock.now()
            if progress.isFinished(settings.stopCondition, now: now) {
                reason = .completed
                break loop
            }

            let cursor = emitter.cursorLocation()

            var clicksThisTick = settings.clicksPerTick
            if let remaining = progress.remainingClicks(settings.stopCondition) {
                clicksThisTick = min(clicksThisTick, remaining)
            }
            if clicksThisTick > 0 {
                if let fixedTarget, cursor != fixedTarget {
                    emitter.move(to: fixedTarget)
                }
                emitter.click(
                    at: fixedTarget ?? cursor,
                    button: settings.button,
                    clickCount: clicksThisTick
                )
                progress.record(clicksEmitted: clicksThisTick)
                hasPlacedPointer = true
            }

            now = clock.now()
            if progress.isFinished(settings.stopCondition, now: now) {
                reason = .completed
                break loop
            }

            deadline = scheduler.advance(now: now)
            if let hardEnd, deadline > hardEnd { deadline = hardEnd }

            if now - lastPublish >= statusInterval {
                lastPublish = now
                publish(status: snapshot(progress: progress, now: now, running: true, reason: nil))
            }
        }

        let end = clock.now()
        let final = snapshot(progress: progress, now: end, running: false, reason: reason)

        lock.lock()
        running = false
        stopRequested = false
        worker = nil
        status = final
        lock.unlock()

        publish(status: final)
        callbackQueue.async { [weak self] in self?.onStop?(reason) }
    }

    private var isStopRequested: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopRequested
    }

    private func snapshot(
        progress: RunProgress,
        now: TimeInterval,
        running: Bool,
        reason: StopReason?
    ) -> RunStatus {
        var snapshot = RunStatus()
        snapshot.isRunning = running
        snapshot.clicks = progress.clicks
        snapshot.elapsed = progress.elapsed(now: now)
        snapshot.measuredClicksPerSecond = progress.actualClicksPerSecond(now: now)
        snapshot.lastStopReason = reason
        return snapshot
    }

    private func publish(status: RunStatus) {
        lock.lock()
        if status.isRunning { self.status = status }
        lock.unlock()
        callbackQueue.async { [weak self] in self?.onStatusChange?(status) }
    }
}
