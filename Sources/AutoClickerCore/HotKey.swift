import AppKit
import Carbon.HIToolbox
import Foundation

/// A system-wide key combination.
///
/// Stored as a Carbon virtual key code plus Carbon modifier mask, which is what
/// `RegisterEventHotKey` wants. Carbon hot keys are used deliberately: unlike an
/// `NSEvent` global monitor they work without the Accessibility permission and fire even
/// while another app is frontmost — exactly what a panic stop needs.
public struct HotKeyCombo: Codable, Equatable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// ⌥⌘C — a combination no standard app claims, easy to hit one-handed.
    public static let defaultCombo = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_C),
        carbonModifiers: UInt32(optionKey | cmdKey)
    )

    public init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        // Require at least one non-shift modifier: a bare key would swallow normal typing
        // system-wide, and shift alone isn't enough to make a combination safe.
        guard carbon != 0, carbon != UInt32(shiftKey) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: carbon)
    }

    /// Human-readable form, e.g. "⌥⌘C".
    public var displayString: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + KeyCodeNames.name(for: keyCode)
    }
}

/// Registers one global hot key at a time and calls back when it fires.
public final class HotKeyManager {
    private static let signature: OSType = 0x4143_4C4B  // 'ACLK'
    private static let lock = NSLock()
    private static var handlers: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var eventHandler: EventHandlerRef?

    private var hotKeyRef: EventHotKeyRef?
    private var identifier: UInt32?

    /// Fires on the main thread when the registered combination is pressed.
    public var onTrigger: (() -> Void)?

    public init() {}

    deinit { unregister() }

    /// Replaces any previous registration. Returns `false` if the combination is already
    /// claimed by another app — the caller should tell the user to pick a different one.
    @discardableResult
    public func register(_ combo: HotKeyCombo) -> Bool {
        unregister()
        Self.installDispatcherIfNeeded()

        Self.lock.lock()
        let id = Self.nextID
        Self.nextID += 1
        Self.handlers[id] = { [weak self] in self?.onTrigger?() }
        Self.lock.unlock()

        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )

        guard status == noErr, let ref else {
            Self.lock.lock()
            Self.handlers.removeValue(forKey: id)
            Self.lock.unlock()
            return false
        }

        hotKeyRef = ref
        identifier = id
        return true
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let identifier {
            Self.lock.lock()
            Self.handlers.removeValue(forKey: identifier)
            Self.lock.unlock()
            self.identifier = nil
        }
    }

    /// One process-wide Carbon event handler fans out to every registered manager.
    private static func installDispatcherIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard eventHandler == nil else { return }

        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var ref: EventHandlerRef?
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr, hotKeyID.signature == HotKeyManager.signature else {
                    return OSStatus(eventNotHandledErr)
                }

                HotKeyManager.lock.lock()
                let handler = HotKeyManager.handlers[hotKeyID.id]
                HotKeyManager.lock.unlock()

                guard let handler else { return OSStatus(eventNotHandledErr) }
                DispatchQueue.main.async(execute: handler)
                return noErr
            },
            1,
            &spec,
            nil,
            &ref
        )
        eventHandler = ref
    }
}

/// Maps virtual key codes to the label shown in the UI.
enum KeyCodeNames {
    private static let special: [Int: String] = [
        kVK_Space: "Space",
        kVK_Return: "↩",
        kVK_Tab: "⇥",
        kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋",
        kVK_LeftArrow: "←",
        kVK_RightArrow: "→",
        kVK_UpArrow: "↑",
        kVK_DownArrow: "↓",
        kVK_Home: "↖",
        kVK_End: "↘",
        kVK_PageUp: "⇞",
        kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    static func name(for keyCode: UInt32) -> String {
        if let name = special[Int(keyCode)] { return name }
        if let character = translate(keyCode: keyCode) { return character.uppercased() }
        return "Key \(keyCode)"
    }

    /// Asks the current keyboard layout what character the key produces, so the label is
    /// right on non-US layouts (AZERTY, Dvorak, …).
    private static func translate(keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?
            .takeRetainedValue(),
            let layoutPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }

        let layoutData = Unmanaged<CFData>.fromOpaque(layoutPointer).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)

        let status = layoutData.withUnsafeBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(
                base.assumingMemoryBound(to: UCKeyboardLayout.self),
                UInt16(keyCode),
                UInt16(kUCKeyActionDisplay),
                0,
                UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit),
                &deadKeyState,
                characters.count,
                &length,
                &characters
            )
        }

        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: characters, count: length)
    }
}
