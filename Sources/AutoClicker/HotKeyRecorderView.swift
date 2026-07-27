import AppKit
import AutoClickerCore
import SwiftUI

/// Click to record a new global shortcut; press Escape to cancel.
///
/// Recording uses a *local* event monitor, which only sees keys while this panel has focus —
/// so it needs no extra permission. The existing global hotkey is suspended while recording,
/// otherwise pressing it to re-record would start a run instead.
struct HotKeyRecorderView: View {
    let combo: HotKeyCombo
    let onChange: (HotKeyCombo) -> Void
    var onRecordingChange: ((Bool) -> Void)?

    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var showInvalidHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button(action: toggleRecording) {
                Text(isRecording ? "Press keys…" : combo.displayString)
                    .font(.callout.weight(.medium))
                    .frame(minWidth: 80)
            }
            .buttonStyle(.bordered)
            .tint(isRecording ? .accentColor : nil)

            if showInvalidHint {
                Text("Include ⌘, ⌥, or ⌃")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        showInvalidHint = false
        onRecordingChange?(true)

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == 53 {  // Escape
                stopRecording()
                return nil
            }
            if let newCombo = HotKeyCombo(event: event) {
                onChange(newCombo)
                stopRecording()
            } else {
                showInvalidHint = true
            }
            return nil  // Swallow the key so it never reaches the rest of the app.
        }
    }

    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if isRecording {
            isRecording = false
            onRecordingChange?(false)
        }
    }
}
