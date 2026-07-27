import CoreGraphics
import Foundation

/// Which physical mouse button an emitted click represents.
public enum MouseButton: String, Codable, CaseIterable, Sendable {
    case left
    case right
    case middle

    public var displayName: String {
        switch self {
        case .left: return "Left"
        case .right: return "Right"
        case .middle: return "Middle"
        }
    }
}

/// Where each click lands.
public enum ClickTarget: Equatable, Codable, Sendable {
    /// Click wherever the pointer happens to be, leaving it untouched.
    case cursor
    /// Warp the pointer to a fixed screen point (top-left origin) and click there.
    case fixed(CGPoint)

    public var isFixed: Bool {
        if case .fixed = self { return true }
        return false
    }

    public var fixedPoint: CGPoint? {
        if case let .fixed(point) = self { return point }
        return nil
    }
}

/// When a run ends on its own.
public enum StopCondition: Equatable, Codable, Sendable {
    /// Run until stopped by the user, the hotkey, or a safety guard.
    case never
    /// Stop after emitting `count` clicks.
    case afterClicks(Int)
    /// Stop after `seconds` of elapsed run time.
    case afterDuration(TimeInterval)
}

/// A validated, immutable description of one auto-click run.
///
/// Values are clamped rather than rejected: the UI keeps working even if a user types
/// something absurd, and the engine can never be handed a rate that would wedge the machine.
public struct ClickSettings: Equatable, Codable, Sendable {
    /// Hard ceiling on emitted clicks per second. Above roughly this rate macOS coalesces
    /// events anyway, and a runaway loop becomes very hard to interrupt.
    public static let maxClicksPerSecond: Double = 200
    public static let minClicksPerSecond: Double = 0.05
    public static let maxJitterFraction: Double = 0.9

    /// Target rate in clicks per second, clamped to [`minClicksPerSecond`, `maxClicksPerSecond`].
    public let clicksPerSecond: Double
    /// Fraction of the interval to randomize by, in [0, `maxJitterFraction`].
    /// 0.1 means each gap is drawn uniformly from ±10% of the nominal interval.
    public let jitterFraction: Double
    public let button: MouseButton
    /// Clicks emitted per tick — 2 produces a real double-click (correct click-state chain),
    /// not two unrelated clicks.
    public let clicksPerTick: Int
    public let target: ClickTarget
    public let stopCondition: StopCondition

    public init(
        clicksPerSecond: Double = 10,
        jitterFraction: Double = 0,
        button: MouseButton = .left,
        clicksPerTick: Int = 1,
        target: ClickTarget = .cursor,
        stopCondition: StopCondition = .never
    ) {
        self.clicksPerSecond = ClickSettings.clamp(
            clicksPerSecond.isFinite ? clicksPerSecond : 10,
            ClickSettings.minClicksPerSecond,
            ClickSettings.maxClicksPerSecond
        )
        self.jitterFraction = ClickSettings.clamp(
            jitterFraction.isFinite ? jitterFraction : 0,
            0,
            ClickSettings.maxJitterFraction
        )
        self.button = button
        self.clicksPerTick = Int(ClickSettings.clamp(Double(clicksPerTick), 1, 3))
        self.target = target

        switch stopCondition {
        case .never:
            self.stopCondition = .never
        case let .afterClicks(count):
            self.stopCondition = count > 0 ? .afterClicks(count) : .never
        case let .afterDuration(seconds):
            self.stopCondition = seconds > 0 && seconds.isFinite ? .afterDuration(seconds) : .never
        }
    }

    /// Nominal gap between ticks, in seconds.
    public var interval: TimeInterval { 1.0 / clicksPerSecond }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(max(value, low), high)
    }
}
