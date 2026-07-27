import AutoClickerCore
import CoreGraphics
import Foundation

func runSettingsTests(_ t: TestRunner) {
    t.suite("ClickSettings")

    t.test("rate is clamped to the safe ceiling") {
        t.expectEqual(
            ClickSettings(clicksPerSecond: 100_000).clicksPerSecond,
            ClickSettings.maxClicksPerSecond
        )
    }

    t.test("rate is clamped to the floor") {
        t.expectEqual(
            ClickSettings(clicksPerSecond: 0).clicksPerSecond,
            ClickSettings.minClicksPerSecond
        )
        t.expectEqual(
            ClickSettings(clicksPerSecond: -5).clicksPerSecond,
            ClickSettings.minClicksPerSecond
        )
    }

    t.test("non-finite rate falls back to a usable default") {
        // NaN and infinity are garbage input, not a request to go as fast as possible —
        // fall back to the default rate rather than silently selecting the ceiling.
        t.expectEqual(ClickSettings(clicksPerSecond: .nan).clicksPerSecond, 10)
        t.expectEqual(ClickSettings(clicksPerSecond: .infinity).clicksPerSecond, 10)
        t.expectEqual(ClickSettings(clicksPerSecond: -.infinity).clicksPerSecond, 10)
    }

    t.test("jitter is clamped") {
        t.expectEqual(ClickSettings(jitterFraction: 5).jitterFraction, ClickSettings.maxJitterFraction)
        t.expectEqual(ClickSettings(jitterFraction: -1).jitterFraction, 0)
        t.expectEqual(ClickSettings(jitterFraction: .nan).jitterFraction, 0)
    }

    t.test("clicks per tick is clamped to 1...3") {
        t.expectEqual(ClickSettings(clicksPerTick: 0).clicksPerTick, 1)
        t.expectEqual(ClickSettings(clicksPerTick: -4).clicksPerTick, 1)
        t.expectEqual(ClickSettings(clicksPerTick: 99).clicksPerTick, 3)
    }

    t.test("non-positive stop conditions become 'never'") {
        t.expectEqual(ClickSettings(stopCondition: .afterClicks(0)).stopCondition, .never)
        t.expectEqual(ClickSettings(stopCondition: .afterClicks(-2)).stopCondition, .never)
        t.expectEqual(ClickSettings(stopCondition: .afterDuration(-3)).stopCondition, .never)
        t.expectEqual(ClickSettings(stopCondition: .afterDuration(.nan)).stopCondition, .never)
    }

    t.test("valid stop conditions survive") {
        t.expectEqual(ClickSettings(stopCondition: .afterClicks(7)).stopCondition, .afterClicks(7))
        t.expectEqual(
            ClickSettings(stopCondition: .afterDuration(2.5)).stopCondition,
            .afterDuration(2.5)
        )
    }

    t.test("interval matches the rate") {
        t.expectClose(ClickSettings(clicksPerSecond: 20).interval, 0.05, accuracy: 1e-12)
        t.expectClose(ClickSettings(clicksPerSecond: 1).interval, 1, accuracy: 1e-12)
    }

    t.test("settings round-trip through Codable") {
        let original = ClickSettings(
            clicksPerSecond: 12.5,
            jitterFraction: 0.2,
            button: .middle,
            clicksPerTick: 2,
            target: .fixed(CGPoint(x: 400, y: 300)),
            stopCondition: .afterDuration(15)
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ClickSettings.self, from: data)
        t.expectEqual(decoded, original)
    }

    t.test("target helpers report the right shape") {
        t.expect(ClickTarget.cursor.fixedPoint == nil)
        t.expect(!ClickTarget.cursor.isFixed)
        let fixed = ClickTarget.fixed(CGPoint(x: 3, y: 4))
        t.expect(fixed.isFixed)
        t.expectEqual(fixed.fixedPoint, CGPoint(x: 3, y: 4))
    }

    t.suite("HotKeyCombo")

    t.test("default combo renders as ⌥⌘C") {
        t.expectEqual(HotKeyCombo.defaultCombo.displayString, "⌥⌘C")
    }

    t.test("combo round-trips through Codable") {
        let data = try JSONEncoder().encode(HotKeyCombo.defaultCombo)
        let decoded = try JSONDecoder().decode(HotKeyCombo.self, from: data)
        t.expectEqual(decoded, HotKeyCombo.defaultCombo)
    }

    t.test("modifier symbols are ordered like macOS menus") {
        // cmdKey | shiftKey | optionKey | controlKey
        let combo = HotKeyCombo(keyCode: 0, carbonModifiers: 0x100 | 0x200 | 0x800 | 0x1000)
        t.expect(combo.displayString.hasPrefix("⌃⌥⇧⌘"), "got \(combo.displayString)")
    }
}
