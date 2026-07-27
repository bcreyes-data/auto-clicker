import AutoClickerCore
import CoreGraphics
import Foundation

private let callbackQueue = DispatchQueue(label: "autoclicker.tests.callbacks")

private struct Fixture {
    let emitter = FakeEmitter()
    let clock = VirtualClock()
    let engine: ClickEngine

    init() {
        engine = ClickEngine(emitter: emitter, clock: clock, callbackQueue: callbackQueue)
    }

    /// Starts a run and blocks until it ends. Returns the stop reason, or nil on timeout.
    @discardableResult
    func run(
        _ settings: ClickSettings,
        safetyGuard: ClickEngine.SafetyGuard? = nil,
        timeout: TimeInterval = 10
    ) -> StopReason? {
        let done = DispatchSemaphore(value: 0)
        let box = ReasonBox()
        engine.onStop = { reason in
            box.value = reason
            done.signal()
        }
        _ = engine.start(settings: settings, safetyGuard: safetyGuard)
        guard done.wait(timeout: .now() + timeout) == .success else { return nil }
        return box.value
    }
}

private final class ReasonBox: @unchecked Sendable {
    var value: StopReason?
}

func runEngineTests(_ t: TestRunner) {
    t.suite("ClickEngine")

    t.test("emits exactly the requested number of clicks") {
        let f = Fixture()
        let reason = f.run(ClickSettings(clicksPerSecond: 50, stopCondition: .afterClicks(25)))
        t.expectEqual(reason, .completed)
        t.expectEqual(f.emitter.totalClicks, 25)
    }

    t.test("a click limit is not overshot by multi-click ticks") {
        let f = Fixture()
        // 5 clicks at 2 per tick must end on 5, not round up to 6.
        let reason = f.run(
            ClickSettings(clicksPerSecond: 50, clicksPerTick: 2, stopCondition: .afterClicks(5))
        )
        t.expectEqual(reason, .completed)
        t.expectEqual(f.emitter.totalClicks, 5)
        t.expectEqual(f.emitter.emissions.map(\.clickCount), [2, 2, 1])
    }

    t.test("duration limit stops on the boundary") {
        let f = Fixture()
        let reason = f.run(ClickSettings(clicksPerSecond: 10, stopCondition: .afterDuration(1)))
        t.expectEqual(reason, .completed)
        // Clicks at t = 0.0 … 0.9; the tick at t = 1.0 is the stop, not another click.
        t.expectEqual(f.emitter.totalClicks, 10)
    }

    t.test("the first click is immediate") {
        let f = Fixture()
        let start = f.clock.now()
        f.run(ClickSettings(clicksPerSecond: 1, stopCondition: .afterClicks(1)))
        t.expectEqual(f.emitter.totalClicks, 1)
        t.expectClose(f.clock.now(), start, accuracy: 0, "a 1-click run should not wait first")
    }

    t.test("a fixed target ignores where the pointer is") {
        let f = Fixture()
        let target = CGPoint(x: 640, y: 480)
        f.emitter.cursor = CGPoint(x: 5, y: 5)
        f.run(
            ClickSettings(clicksPerSecond: 50, target: .fixed(target), stopCondition: .afterClicks(3))
        )
        t.expectEqual(f.emitter.emissions.map(\.point), Array(repeating: target, count: 3))
    }

    t.test("the cursor target follows the pointer") {
        let f = Fixture()
        f.emitter.cursor = CGPoint(x: 111, y: 222)
        f.run(ClickSettings(clicksPerSecond: 50, stopCondition: .afterClicks(1)))
        t.expectEqual(f.emitter.emissions.first?.point, CGPoint(x: 111, y: 222))
    }

    t.test("the chosen mouse button is used") {
        let f = Fixture()
        f.run(ClickSettings(clicksPerSecond: 50, button: .right, stopCondition: .afterClicks(2)))
        t.expectEqual(f.emitter.emissions.map(\.button), [.right, .right])
    }

    t.test("the safety guard fires before any click is sent") {
        let f = Fixture()
        f.emitter.cursor = .zero
        let reason = f.run(
            ClickSettings(clicksPerSecond: 50, stopCondition: .afterClicks(100)),
            safetyGuard: { $0 == .zero }
        )
        t.expectEqual(reason, .safetyGuard)
        t.expectEqual(f.emitter.totalClicks, 0)
    }

    t.test("the safety guard stops an unbounded run mid-flight") {
        let f = Fixture()
        let emitter = f.emitter
        let reason = f.run(
            ClickSettings(clicksPerSecond: 100, stopCondition: .never),
            safetyGuard: { _ in emitter.totalClicks >= 10 }
        )
        t.expectEqual(reason, .safetyGuard)
        t.expectEqual(emitter.totalClicks, 10)
    }

    t.test("a stop request ends an unbounded run") {
        let f = Fixture()
        let emitter = f.emitter
        let engine = f.engine
        // Stopping from the guard exercises the same race a hotkey press hits: the request
        // lands on another thread while the loop is between ticks.
        let reason = f.run(ClickSettings(clicksPerSecond: 100)) { _ in
            if emitter.totalClicks >= 5 { engine.stop() }
            return false
        }
        t.expectEqual(reason, .userRequested)
        t.expect(!engine.isRunning)
    }

    t.test("a second run cannot start on top of the first") {
        let f = Fixture()
        let emitter = f.emitter
        let engine = f.engine
        let box = SecondStartBox()
        f.run(ClickSettings(clicksPerSecond: 100)) { _ in
            if box.result == nil {
                box.result = engine.start(settings: ClickSettings())
                engine.stop()
            }
            return false
        }
        t.expectEqual(box.result, false)
        t.expect(emitter.totalClicks > 0)
    }

    t.test("the final status describes the run") {
        let f = Fixture()
        f.run(ClickSettings(clicksPerSecond: 10, stopCondition: .afterClicks(20)))
        let status = f.engine.currentStatus
        t.expect(!status.isRunning)
        t.expectEqual(status.clicks, 20)
        t.expectEqual(status.lastStopReason, .completed)
        t.expectClose(status.elapsed, 1.9, accuracy: 1e-6)
        t.expectClose(status.measuredClicksPerSecond, 20 / 1.9, accuracy: 1e-6)
    }

    t.test("the engine is reusable after a run") {
        let f = Fixture()
        f.run(ClickSettings(clicksPerSecond: 50, stopCondition: .afterClicks(3)))
        t.expect(!f.engine.isRunning)
        f.run(ClickSettings(clicksPerSecond: 50, stopCondition: .afterClicks(4)))
        t.expectEqual(f.emitter.totalClicks, 7)
    }

    t.test("stopping an idle engine is harmless") {
        let f = Fixture()
        f.engine.stop()
        t.expect(!f.engine.isRunning)
    }

    t.test("toggle starts then stops") {
        let f = Fixture()
        let done = DispatchSemaphore(value: 0)
        f.engine.onStop = { _ in done.signal() }
        let started = f.engine.toggle(settings: ClickSettings(clicksPerSecond: 5))
        t.expect(started, "toggle on an idle engine should start a run")
        // The virtual clock makes an unbounded run spin fast; stop it right away.
        f.engine.stop()
        t.expect(done.wait(timeout: .now() + 10) == .success, "run did not stop")
        t.expect(!f.engine.isRunning)
    }

    t.test("status callbacks report a live run") {
        let f = Fixture()
        let box = StatusBox()
        f.engine.onStatusChange = { status in box.append(status) }
        f.run(ClickSettings(clicksPerSecond: 50, stopCondition: .afterClicks(10)))
        // Callbacks are async; give the queue a moment to drain.
        callbackQueue.sync {}
        t.expect(box.all.contains { $0.isRunning }, "expected at least one running status")
        t.expect(box.all.last?.isRunning == false, "the last status must report stopped")
        t.expectEqual(box.all.last?.clicks, 10)
    }

    t.test("a real SystemClock run keeps close to the requested rate") {
        // The only test that uses wall time — it guards the actual timing path.
        let emitter = FakeEmitter()
        let engine = ClickEngine(
            emitter: emitter,
            clock: SystemClock(),
            callbackQueue: callbackQueue
        )
        let done = DispatchSemaphore(value: 0)
        engine.onStop = { _ in done.signal() }

        let started = Date()
        _ = engine.start(settings: ClickSettings(clicksPerSecond: 100, stopCondition: .afterClicks(50)))
        t.expect(done.wait(timeout: .now() + 10) == .success, "run did not finish")
        let elapsed = Date().timeIntervalSince(started)

        t.expectEqual(emitter.totalClicks, 50)
        // 50 clicks at 100/s ≈ 0.49 s. Generous upper bound so CI noise can't flake it,
        // tight enough to catch a scheduler that is off by 2× or ignoring the rate.
        t.expect(elapsed > 0.35, "finished suspiciously fast: \(elapsed)s")
        t.expect(elapsed < 1.5, "took far too long: \(elapsed)s")
    }
}

private final class SecondStartBox: @unchecked Sendable {
    var result: Bool?
}

private final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [RunStatus] = []

    func append(_ status: RunStatus) {
        lock.lock()
        storage.append(status)
        lock.unlock()
    }

    var all: [RunStatus] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}
