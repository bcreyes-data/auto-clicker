import AutoClickerCore
import Foundation

func runSchedulerTests(_ t: TestRunner) {
    t.suite("ClickScheduler")

    t.test("deadlines do not drift over many ticks") {
        var scheduler = ClickScheduler(interval: 0.01, jitterFraction: 0, startTime: 0)
        var now: TimeInterval = 0
        for _ in 0..<1000 { now = scheduler.advance(now: now) }
        // 1000 ticks at 10 ms must land on 10 s, not 10 s plus accumulated slop.
        t.expectClose(scheduler.nextDeadline, 10, accuracy: 1e-9)
    }

    t.test("late arrivals do not push the cadence out") {
        var scheduler = ClickScheduler(interval: 1, jitterFraction: 0, startTime: 0)
        for tick in 1...5 {
            // Each tick is handled 200 ms late, as if the machine were busy.
            let deadline = scheduler.advance(now: TimeInterval(tick - 1) + 0.2)
            t.expectClose(deadline, TimeInterval(tick), accuracy: 1e-9)
        }
    }

    t.test("resynchronizes instead of firing a backlog after a long stall") {
        var scheduler = ClickScheduler(interval: 0.1, jitterFraction: 0, startTime: 0)
        // Simulate the machine sleeping for a minute between ticks.
        let deadline = scheduler.advance(now: 60)
        t.expectClose(deadline, 60.1, accuracy: 1e-9, "should resume from now, not replay the gap")
    }

    t.test("jitter stays in bounds and never inverts") {
        var scheduler = ClickScheduler(
            interval: 0.1,
            jitterFraction: 0.5,
            startTime: 0,
            rng: SplitMix64(seed: 42)
        )
        var previous: TimeInterval = 0
        var sawSpread = false
        for _ in 0..<2000 {
            let deadline = scheduler.advance(now: previous)
            let gap = deadline - previous
            t.expect(gap > 0, "gap must be positive, got \(gap)")
            t.expect(gap <= 0.15 + 1e-9, "gap above upper bound: \(gap)")
            t.expect(gap >= 0.05 - 1e-9, "gap below lower bound: \(gap)")
            if abs(gap - 0.1) > 0.01 { sawSpread = true }
            previous = deadline
        }
        t.expect(sawSpread, "jitter should actually vary the gaps")
    }

    t.test("jitter averages out to the nominal rate") {
        var scheduler = ClickScheduler(
            interval: 0.1,
            jitterFraction: 0.3,
            startTime: 0,
            rng: SplitMix64(seed: 7)
        )
        var now: TimeInterval = 0
        for _ in 0..<5000 { now = scheduler.advance(now: now) }
        t.expectClose(now / 5000, 0.1, accuracy: 0.002)
    }

    t.test("zero jitter produces an exactly uniform cadence") {
        var scheduler = ClickScheduler(interval: 0.25, jitterFraction: 0, startTime: 0)
        var previous: TimeInterval = 0
        for _ in 0..<50 {
            let deadline = scheduler.advance(now: previous)
            t.expectClose(deadline - previous, 0.25, accuracy: 1e-12)
            previous = deadline
        }
    }

    t.test("seeded jitter is reproducible") {
        func run() -> [TimeInterval] {
            var scheduler = ClickScheduler(
                interval: 0.1,
                jitterFraction: 0.4,
                startTime: 0,
                rng: SplitMix64(seed: 99)
            )
            var now: TimeInterval = 0
            return (0..<20).map { _ in
                now = scheduler.advance(now: now)
                return now
            }
        }
        t.expectEqual(run(), run())
    }

    t.test("a zero interval cannot wedge the loop") {
        var scheduler = ClickScheduler(interval: 0, jitterFraction: 0, startTime: 0)
        t.expect(scheduler.advance(now: 0) > 0)
    }

    t.suite("RunProgress")

    t.test("'never' never finishes") {
        var progress = RunProgress(startTime: 0)
        progress.record(clicksEmitted: 1_000_000)
        t.expect(!progress.isFinished(.never, now: 1e9))
    }

    t.test("click limit finishes exactly at the limit") {
        var progress = RunProgress(startTime: 0)
        progress.record(clicksEmitted: 4)
        t.expect(!progress.isFinished(.afterClicks(5), now: 0))
        progress.record(clicksEmitted: 1)
        t.expect(progress.isFinished(.afterClicks(5), now: 0))
    }

    t.test("remaining clicks is nil unless a click limit is set") {
        let progress = RunProgress(startTime: 0)
        t.expect(progress.remainingClicks(.never) == nil)
        t.expect(progress.remainingClicks(.afterDuration(10)) == nil)
        t.expectEqual(progress.remainingClicks(.afterClicks(3)), 3)
    }

    t.test("duration limit uses elapsed time") {
        let progress = RunProgress(startTime: 100)
        t.expect(!progress.isFinished(.afterDuration(5), now: 104.9))
        t.expect(progress.isFinished(.afterDuration(5), now: 105))
    }

    t.test("measured rate has no divide-by-zero at t=0") {
        var progress = RunProgress(startTime: 0)
        progress.record(clicksEmitted: 50)
        t.expectClose(progress.actualClicksPerSecond(now: 5), 10, accuracy: 1e-9)
        t.expectClose(progress.actualClicksPerSecond(now: 0), 0, accuracy: 0)
    }

    t.test("elapsed never goes negative") {
        let progress = RunProgress(startTime: 100)
        t.expectClose(progress.elapsed(now: 50), 0, accuracy: 0)
    }
}
