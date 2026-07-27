import AppKit
import CoreGraphics
import Foundation

/// Emergency stops that don't rely on the app having focus.
///
/// The hotkey is the primary way to stop a run, but a fast-enough click rate can make it hard
/// to interact with anything. Slamming the pointer into a screen corner is a gesture that
/// always works, needs no key combination, and is nearly impossible to trigger by accident.
public enum SafetyGuards {
    /// Builds a guard that fires when the pointer sits within `margin` points of any corner
    /// of any screen.
    ///
    /// Screen geometry is captured once, when the guard is created, so the returned closure
    /// is safe to call from the engine's background thread. Call this on the main thread at
    /// the moment a run starts.
    @MainActor
    public static func screenCorners(margin: CGFloat = 6) -> ClickEngine.SafetyGuard {
        let corners = cornerPoints()
        let marginSquared = margin * margin
        return { point in
            for corner in corners {
                let dx = point.x - corner.x
                let dy = point.y - corner.y
                if dx * dx + dy * dy <= marginSquared { return true }
            }
            return false
        }
    }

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
