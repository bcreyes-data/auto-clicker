import AppKit
import CoreGraphics
import Foundation

/// Emergency stops that don't rely on the app having focus.
///
/// The hotkey is the primary way to stop a run, but a fast-enough click rate can make it hard
/// to interact with anything. Slamming the pointer into a screen corner is a gesture that
/// always works, needs no key combination, and is nearly impossible to trigger by accident.
public enum SafetyGuards {
    /// Corners of every attached screen, in global display coordinates (top-left origin),
    /// which is the space `CGEvent` locations use.
    @MainActor
    static func cornerPoints() -> [CGPoint] {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return [] }
        let flipHeight = primary.frame.maxY

        var points: [CGPoint] = []
        points.reserveCapacity(screens.count * 4)

        for screen in screens {
            let frame = screen.frame
            let top = flipHeight - frame.maxY
            let bottom = flipHeight - frame.minY
            // Inset by a point: the pointer can never actually reach maxX/maxY.
            let left = frame.minX
            let right = frame.maxX - 1
            points.append(CGPoint(x: left, y: top))
            points.append(CGPoint(x: right, y: top))
            points.append(CGPoint(x: left, y: bottom - 1))
            points.append(CGPoint(x: right, y: bottom - 1))
        }
        return points
    }
}

/// A corner guard: fires when the pointer sits within `margin` points of any screen corner, and
/// its geometry can be refreshed while a run is in flight.
///
/// A one-shot snapshot taken at run start goes stale the moment a display is plugged in or
/// unplugged mid-run. This holds the geometry behind a lock so the main thread can call
/// `refresh()` on `NSApplication.didChangeScreenParametersNotification` while the engine's
/// background thread keeps reading through `guardClosure()`.
public final class RefreshableScreenGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var corners: [CGPoint]
    private let marginSquared: CGFloat

    @MainActor
    public init(margin: CGFloat = 6) {
        self.marginSquared = margin * margin
        self.corners = SafetyGuards.cornerPoints()
    }

    /// Re-snapshots screen geometry. Call on the main thread whenever it may have changed.
    @MainActor
    public func refresh() {
        let updated = SafetyGuards.cornerPoints()
        lock.lock()
        corners = updated
        lock.unlock()
    }

    /// A `ClickEngine.SafetyGuard` closure backed by this guard's current geometry.
    public func guardClosure() -> ClickEngine.SafetyGuard {
        { [weak self] point in
            guard let self else { return false }
            self.lock.lock()
            let corners = self.corners
            let marginSquared = self.marginSquared
            self.lock.unlock()
            for corner in corners {
                let dx = point.x - corner.x
                let dy = point.y - corner.y
                if dx * dx + dy * dy <= marginSquared { return true }
            }
            return false
        }
    }
}
