import CoreGraphics
import Foundation

/// Posts synthetic mouse events. Abstracted so the engine can be exercised in tests
/// without touching the real cursor.
public protocol ClickEmitting: AnyObject, Sendable {
    /// Current pointer location in global display coordinates (top-left origin).
    func cursorLocation() -> CGPoint

    /// Emit `clickCount` clicks of `button` at `point`.
    ///
    /// `clickCount` > 1 must produce a genuine multi-click chain (escalating click state),
    /// which is what apps look at to distinguish a double-click from two single clicks.
    func click(at point: CGPoint, button: MouseButton, clickCount: Int)

    /// Move the pointer to `point` without clicking.
    ///
    /// A click alone moves the cursor as a side effect, but posts no `mouseMoved` event —
    /// apps that track hover state (menus, hover-activated buttons) never see the pointer
    /// arrive and may ignore the click that follows. Call this before clicking a fixed target.
    func move(to point: CGPoint)
}

/// Production emitter built on Quartz `CGEvent`s posted to the HID event tap, so the events
/// are indistinguishable from a physical mouse to every app on the system.
///
/// Requires the Accessibility permission; see `AccessibilityPermission`.
public final class CGEventClickEmitter: ClickEmitting, @unchecked Sendable {
    private let source: CGEventSource?

    public init() {
        // `.hidSystemState` keeps synthesized events consistent with real hardware state,
        // so modifier keys the user is physically holding still apply to our clicks.
        let source = CGEventSource(stateID: .hidSystemState)
        // Don't blank out the user's own input after we post: without this, macOS suppresses
        // local mouse events for a short window and the pointer feels frozen while running.
        source?.localEventsSuppressionInterval = 0
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )
        self.source = source
    }

    public func cursorLocation() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    public func click(at point: CGPoint, button: MouseButton, clickCount: Int) {
        let (downType, upType, cgButton) = Self.eventTypes(for: button)
        let count = min(max(clickCount, 1), 3)

        for state in 1...count {
            post(type: downType, at: point, button: cgButton, clickState: state)
            post(type: upType, at: point, button: cgButton, clickState: state)
        }
    }

    public func move(to point: CGPoint) {
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: .mouseMoved,
            mouseCursorPosition: point,
            mouseButton: .left
        ) else { return }
        event.post(tap: .cghidEventTap)
    }

    private func post(type: CGEventType, at point: CGPoint, button: CGMouseButton, clickState: Int) {
        guard let event = CGEvent(
            mouseEventSource: source,
            mouseType: type,
            mouseCursorPosition: point,
            mouseButton: button
        ) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        event.post(tap: .cghidEventTap)
    }

    private static func eventTypes(
        for button: MouseButton
    ) -> (down: CGEventType, up: CGEventType, button: CGMouseButton) {
        switch button {
        case .left: return (.leftMouseDown, .leftMouseUp, .left)
        case .right: return (.rightMouseDown, .rightMouseUp, .right)
        case .middle: return (.otherMouseDown, .otherMouseUp, .center)
        }
    }
}
