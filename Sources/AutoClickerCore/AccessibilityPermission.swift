import AppKit
import ApplicationServices
import Foundation

/// Posting synthetic mouse events requires the app to be trusted for Accessibility.
/// Without it `CGEvent.post` silently does nothing — no error, no clicks — so the app checks
/// up front and tells the user plainly instead of appearing broken.
public enum AccessibilityPermission {
    /// Whether this process is currently trusted. Cheap enough to poll.
    public static var isGranted: Bool {
        AXIsProcessTrusted()
    }

    /// Checks trust and, if missing, asks macOS to show its "grant access" prompt.
    /// The prompt appears at most once per app per login session.
    @discardableResult
    public static func requestIfNeeded() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Opens System Settings directly on the Accessibility pane, for the case where the
    /// user dismissed the prompt or needs to re-add the app after an update.
    public static func openSystemSettings() {
        let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        guard let url else { return }
        NSWorkspace.shared.open(url)
    }
}
