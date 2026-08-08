import AppKit
import AutoClickerCore
import Combine
import CoreGraphics
import Foundation
import ServiceManagement

/// How a run should end, in the form the UI presents it.
enum StopMode: String, Codable, CaseIterable, Identifiable {
    case never
    case clicks
    case duration

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .never: return "Never"
        case .clicks: return "Clicks"
        case .duration: return "Seconds"
        }
    }
}

/// Everything the UI binds to: settings, live status, permission state, hotkey.
///
/// Owns the single `ClickEngine` instance and is the only place that decides when a run
/// starts or stops, so the hotkey, the button, and the countdown can't fight each other.
@MainActor
final class AppModel: ObservableObject {
    // MARK: Settings

    @Published var clicksPerSecond: Double = 10
    @Published var jitterPercent: Double = 0
    @Published var button: MouseButton = .left
    @Published var clicksPerTick: Int = 1
    @Published var useFixedPosition: Bool = false
    @Published var fixedX: Double = 0
    @Published var fixedY: Double = 0
    @Published var stopMode: StopMode = .never
    @Published var stopAfterClicks: Int = 100
    @Published var stopAfterSeconds: Double = 30
    @Published var startDelaySeconds: Int = 0
    @Published var cornerGuardEnabled: Bool = true
    /// Stop if the pointer drifts away from a fixed target — the corner guard is effectively
    /// unreachable at high fixed-point rates, since each click warps the pointer straight back.
    @Published var pointerGuardEnabled: Bool = true
    @Published var hotKey: HotKeyCombo = .defaultCombo
    @Published var launchAtLogin: Bool = false {
        didSet { applyLaunchAtLogin() }
    }

    // MARK: Live state

    @Published private(set) var isRunning = false
    @Published private(set) var status = RunStatus()
    @Published private(set) var accessibilityGranted = AccessibilityPermission.isGranted
    @Published private(set) var countdownRemaining: Int = 0
    @Published private(set) var hotKeyRegistrationFailed = false
    /// Short, human-readable note about the last thing that happened.
    @Published private(set) var message: String?

    private let engine: ClickEngine
    private let hotKeyManager = HotKeyManager()
    private var countdownTimer: Timer?
    private var permissionTimer: Timer?
    private var saveCancellable: AnyCancellable?
    private var isLoading = true
    /// Live only while a run with the corner guard enabled is in flight, so its geometry can be
    /// refreshed if a display is plugged in or unplugged mid-run.
    private var screenGuard: RefreshableScreenGuard?
    private var screenParamsObserver: NSObjectProtocol?

    var isCountingDown: Bool { countdownRemaining > 0 }

    /// True when the app is busy in any sense — used to disable settings controls.
    var isBusy: Bool { isRunning || isCountingDown }

    init(engine: ClickEngine = ClickEngine(emitter: CGEventClickEmitter())) {
        self.engine = engine
        load()
        isLoading = false

        engine.onStatusChange = { [weak self] status in
            guard let self else { return }
            self.status = status
            self.isRunning = status.isRunning
        }
        engine.onStop = { [weak self] reason in
            self?.handleStop(reason: reason)
        }

        registerHotKey()
        startPermissionPolling()

        screenParamsObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.screenGuard?.refresh() }
        }

        // Persist on any change, coalesced so dragging a slider doesn't hammer the disk.
        saveCancellable = objectWillChange
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.save() }
    }

    deinit {
        if let screenParamsObserver {
            NotificationCenter.default.removeObserver(screenParamsObserver)
        }
    }

    // MARK: - Derived settings

    var settings: ClickSettings {
        ClickSettings(
            clicksPerSecond: clicksPerSecond,
            jitterFraction: jitterPercent / 100,
            button: button,
            clicksPerTick: clicksPerTick,
            target: useFixedPosition ? .fixed(CGPoint(x: fixedX, y: fixedY)) : .cursor,
            stopCondition: stopCondition
        )
    }

    private var stopCondition: StopCondition {
        switch stopMode {
        case .never: return .never
        case .clicks: return .afterClicks(stopAfterClicks)
        case .duration: return .afterDuration(stopAfterSeconds)
        }
    }

    /// What the status line shows.
    var statusText: String {
        if isCountingDown { return "Starting in \(countdownRemaining)…" }
        if isRunning {
            let rate = String(format: "%.1f", status.measuredClicksPerSecond)
            return "Running · \(status.clicks) clicks · \(rate)/s"
        }
        if let message { return message }
        if status.clicks > 0 {
            return "Stopped · \(status.clicks) clicks"
        }
        return "Idle"
    }

    // MARK: - Run control

    /// Single entry point for the button and the hotkey.
    func toggle() {
        if isBusy {
            stop()
        } else {
            start()
        }
    }

    func start() {
        guard !isBusy else { return }

        refreshPermission()
        guard accessibilityGranted else {
            message = "Accessibility access is required."
            AccessibilityPermission.requestIfNeeded()
            return
        }

        message = nil

        guard startDelaySeconds > 0 else {
            beginRun()
            return
        }

        countdownRemaining = startDelaySeconds
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickCountdown() }
        }
    }

    func stop() {
        if isCountingDown {
            cancelCountdown()
            message = "Cancelled"
            return
        }
        engine.stop()
    }

    private func tickCountdown() {
        countdownRemaining -= 1
        if countdownRemaining <= 0 {
            cancelCountdown()
            beginRun()
        }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        countdownRemaining = 0
    }

    private func beginRun() {
        // Built here, on the main thread, because it snapshots screen geometry. Kept around
        // (rather than a one-shot closure) so `screenParamsObserver` can refresh it if a
        // display is plugged in or unplugged mid-run.
        let refreshable = cornerGuardEnabled ? RefreshableScreenGuard() : nil
        screenGuard = refreshable
        isRunning = engine.start(
            settings: settings,
            safetyGuard: refreshable?.guardClosure(),
            stopIfPointerMoves: pointerGuardEnabled && useFixedPosition
        )
    }

    private func handleStop(reason: StopReason) {
        isRunning = false
        screenGuard = nil
        switch reason {
        case .userRequested:
            message = nil
        case .completed:
            message = "Finished · \(status.clicks) clicks"
        case .safetyGuard:
            message = "Stopped — pointer hit a screen corner"
        case .pointerMoved:
            message = "Stopped — pointer moved off the target"
        }
    }

    // MARK: - Cursor helpers

    /// Records the pointer's current location as the fixed click target.
    func captureCurrentPointer() {
        let location = CGEvent(source: nil)?.location ?? .zero
        fixedX = location.x.rounded()
        fixedY = location.y.rounded()
        useFixedPosition = true
    }

    // MARK: - Hot key

    func updateHotKey(_ combo: HotKeyCombo) {
        hotKey = combo
        registerHotKey()
    }

    /// Suspends the global hotkey while the user is recording a replacement, so pressing the
    /// current combination types into the recorder instead of toggling a run.
    func setHotKeyRecording(_ recording: Bool) {
        if recording {
            hotKeyManager.unregister()
        } else {
            registerHotKey()
        }
    }

    private func registerHotKey() {
        hotKeyManager.onTrigger = { [weak self] in
            Task { @MainActor in self?.toggle() }
        }
        hotKeyRegistrationFailed = !hotKeyManager.register(hotKey)
    }

    // MARK: - Permission

    private func startPermissionPolling() {
        // macOS gives no notification when Accessibility is granted, so poll while the app
        // is untrusted; once granted, the timer stops paying for itself and is torn down.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPermission() }
        }
    }

    func refreshPermission() {
        let granted = AccessibilityPermission.isGranted
        if granted != accessibilityGranted { accessibilityGranted = granted }
        if granted {
            permissionTimer?.invalidate()
            permissionTimer = nil
        }
    }

    func requestPermission() {
        AccessibilityPermission.requestIfNeeded()
        AccessibilityPermission.openSystemSettings()
    }

    // MARK: - Launch at login

    private func applyLaunchAtLogin() {
        guard !isLoading else { return }
        do {
            if launchAtLogin {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            message = "Couldn't change login item"
        }
    }

    // MARK: - Persistence

    private struct Persisted: Codable {
        var clicksPerSecond: Double
        var jitterPercent: Double
        var button: MouseButton
        var clicksPerTick: Int
        var useFixedPosition: Bool
        var fixedX: Double
        var fixedY: Double
        var stopMode: StopMode
        var stopAfterClicks: Int
        var stopAfterSeconds: Double
        var startDelaySeconds: Int
        var cornerGuardEnabled: Bool
        var hotKey: HotKeyCombo
        var pointerGuardEnabled: Bool?
    }

    private static let defaultsKey = "com.crosbybi.autoclicker.settings"

    private func save() {
        guard !isLoading else { return }
        let state = Persisted(
            clicksPerSecond: clicksPerSecond,
            jitterPercent: jitterPercent,
            button: button,
            clicksPerTick: clicksPerTick,
            useFixedPosition: useFixedPosition,
            fixedX: fixedX,
            fixedY: fixedY,
            stopMode: stopMode,
            stopAfterClicks: stopAfterClicks,
            stopAfterSeconds: stopAfterSeconds,
            startDelaySeconds: startDelaySeconds,
            cornerGuardEnabled: cornerGuardEnabled,
            hotKey: hotKey,
            pointerGuardEnabled: pointerGuardEnabled
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }

    private func load() {
        launchAtLogin = SMAppService.mainApp.status == .enabled

        guard let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
              let state = try? JSONDecoder().decode(Persisted.self, from: data)
        else { return }

        // Route through ClickSettings so a corrupted or hand-edited defaults blob can't display
        // an absurd value (e.g. a rate field reading 1e9) — the engine was already safe since
        // `settings` re-clamps on every read; this fixes what gets displayed.
        let clamped = ClickSettings(
            clicksPerSecond: state.clicksPerSecond,
            jitterFraction: state.jitterPercent / 100,
            clicksPerTick: state.clicksPerTick
        )

        clicksPerSecond = clamped.clicksPerSecond
        jitterPercent = clamped.jitterFraction * 100
        button = state.button
        clicksPerTick = clamped.clicksPerTick
        useFixedPosition = state.useFixedPosition
        fixedX = state.fixedX
        fixedY = state.fixedY
        stopMode = state.stopMode
        stopAfterClicks = state.stopAfterClicks
        stopAfterSeconds = state.stopAfterSeconds
        startDelaySeconds = state.startDelaySeconds
        cornerGuardEnabled = state.cornerGuardEnabled
        hotKey = state.hotKey
        pointerGuardEnabled = state.pointerGuardEnabled ?? true
    }
}
