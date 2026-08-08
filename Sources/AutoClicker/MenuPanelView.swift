import AutoClickerCore
import SwiftUI

/// The panel shown when the menu bar icon is clicked.
struct MenuPanelView: View {
    @ObservedObject var model: AppModel
    @State private var showAdvanced = false

    private static let rateFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        formatter.minimum = NSNumber(value: ClickSettings.minClicksPerSecond)
        formatter.maximum = NSNumber(value: ClickSettings.maxClicksPerSecond)
        return formatter
    }()

    private static let integerFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .none
        formatter.minimum = 0
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !model.accessibilityGranted {
                permissionBanner
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                rateRow
                buttonRow
                clickTypeRow
                positionRow
                stopRow
            }
            .disabled(model.isBusy)

            advancedSection

            Divider()

            footer
        }
        .padding(14)
        .frame(width: 320)
    }

    // MARK: - Sections

    private var header: some View {
        HStack {
            Text("Auto Clicker")
                .font(.headline)
            Spacer()
            HStack(spacing: 5) {
                Circle()
                    .fill(model.isRunning ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 7, height: 7)
                Text(model.isRunning ? "ON" : "OFF")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var permissionBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Accessibility access needed", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text("macOS requires this before any app can send clicks. Add Auto Clicker under Privacy & Security → Accessibility.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") { model.requestPermission() }
                .controlSize(.small)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
    }

    private var rateRow: some View {
        LabeledRow("Clicks / second") {
            HStack(spacing: 4) {
                TextField("", value: $model.clicksPerSecond, formatter: Self.rateFormatter)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 66)
                Stepper("", value: $model.clicksPerSecond, in: rateRange, step: rateStep)
                    .labelsHidden()
            }
        }
    }

    /// Coarser steps at high rates so the stepper stays useful across the whole range.
    private var rateStep: Double {
        switch model.clicksPerSecond {
        case ..<2: return 0.25
        case ..<20: return 1
        default: return 5
        }
    }

    private var rateRange: ClosedRange<Double> {
        ClickSettings.minClicksPerSecond...ClickSettings.maxClicksPerSecond
    }

    private var buttonRow: some View {
        LabeledRow("Mouse button") {
            Picker("", selection: $model.button) {
                ForEach(MouseButton.allCases, id: \.self) { button in
                    Text(button.displayName).tag(button)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }

    private var clickTypeRow: some View {
        LabeledRow("Click type") {
            Picker("", selection: $model.clicksPerTick) {
                Text("Single").tag(1)
                Text("Double").tag(2)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }

    private var positionRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledRow("Click at") {
                Picker("", selection: $model.useFixedPosition) {
                    Text("Cursor").tag(false)
                    Text("Fixed").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            if model.useFixedPosition {
                HStack(spacing: 6) {
                    Text("X")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", value: $model.fixedX, formatter: Self.integerFormatter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 60)
                    Text("Y")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("", value: $model.fixedY, formatter: Self.integerFormatter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 60)
                    Spacer()
                    Button("Use pointer") { model.captureCurrentPointer() }
                        .controlSize(.small)
                        .help("Sets the target to wherever the pointer is right now")
                }
            }
        }
    }

    private var stopRow: some View {
        LabeledRow("Stop after") {
            HStack(spacing: 4) {
                Picker("", selection: $model.stopMode) {
                    ForEach(StopMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 92)

                switch model.stopMode {
                case .never:
                    EmptyView()
                case .clicks:
                    TextField("", value: $model.stopAfterClicks, formatter: Self.integerFormatter)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 66)
                case .duration:
                    TextField("", value: $model.stopAfterSeconds, formatter: Self.rateFormatter)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 66)
                }
            }
        }
    }

    private var advancedSection: some View {
        DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 10) {
                LabeledRow("Randomize") {
                    HStack(spacing: 6) {
                        Slider(value: $model.jitterPercent, in: 0...50)
                        Text("\(Int(model.jitterPercent))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .trailing)
                    }
                }
                .help("Varies each gap by up to this much, so the rhythm isn't perfectly uniform")

                LabeledRow("Start delay") {
                    Stepper(
                        "\(model.startDelaySeconds)s",
                        value: $model.startDelaySeconds,
                        in: 0...30
                    )
                    .font(.callout.monospacedDigit())
                }

                LabeledRow("Hotkey") {
                    HotKeyRecorderView(
                        combo: model.hotKey,
                        onChange: { model.updateHotKey($0) },
                        onRecordingChange: { model.setHotKeyRecording($0) }
                    )
                }

                if model.hotKeyRegistrationFailed {
                    Text("That shortcut is already taken by another app. Pick a different one.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Stop when pointer hits a screen corner", isOn: $model.cornerGuardEnabled)
                    .font(.callout)
                    .help("A panic stop that works even if the hotkey doesn't")

                if model.useFixedPosition {
                    Toggle("Stop if I move the pointer", isOn: $model.pointerGuardEnabled)
                        .font(.callout)
                        .help("Each click warps the pointer back to the target, so the corner stop is unreachable at fixed-point rates — this catches the same case")
                }

                Toggle("Launch at login", isOn: $model.launchAtLogin)
                    .font(.callout)
            }
            .padding(.top, 8)
        }
        .font(.callout)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.hotKey.displayString)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                    .help("Press this anywhere to start or stop")

                Spacer()

                Button(action: model.toggle) {
                    Label(
                        model.isBusy ? "Stop" : "Start",
                        systemImage: model.isBusy ? "stop.fill" : "play.fill"
                    )
                    .frame(minWidth: 62)
                }
                .keyboardShortcut(.defaultAction)
                .tint(model.isBusy ? .red : .accentColor)
                .disabled(!model.accessibilityGranted && !model.isBusy)
            }

            HStack {
                Text(model.statusText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut("q")
            }
        }
    }
}

/// A label on the left, a control on the right — the panel's one layout primitive.
private struct LabeledRow<Content: View>: View {
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 104, alignment: .leading)
            content
            Spacer(minLength: 0)
        }
    }
}
