import AppKit
import SwiftUI

@main
struct AutoClickerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuPanelView(model: model)
        } label: {
            // The icon doubles as the run indicator: at a glance you can tell whether
            // something is clicking, without opening the panel.
            Image(systemName: model.isRunning ? "cursorarrow.click.2" : "cursorarrow.click")
                .accessibilityLabel(model.isRunning ? "Auto Clicker: running" : "Auto Clicker: idle")
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Belt and braces alongside LSUIElement: never take over the Dock or the menu bar.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
