import AppKit
import Carbon

extension QuickShortcut.Modifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.shift) { insert(.shift) }
    }
    var carbon: UInt32 {
        (contains(.command) ? UInt32(cmdKey) : 0)
        | (contains(.option) ? UInt32(optionKey) : 0)
        | (contains(.control) ? UInt32(controlKey) : 0)
        | (contains(.shift) ? UInt32(shiftKey) : 0)
    }
    var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "")
        + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

extension QuickShortcut {
    var displayName: String { modifiers.symbols + keyName }
    private var keyName: String {
        if let name = [UInt16(48): "Tab", 49: "Space", 51: "⌫", 76: "⌤", 117: "⌦",
                       122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
                       101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
                       106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20"][keyCode] { return name }
        // 表示だけを現在の配列に追従させる。保存は仮想keyCodeのまま。
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
           let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) {
            let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue()
            let layout = unsafeBitCast(CFDataGetBytePtr(data), to: UnsafePointer<UCKeyboardLayout>.self)
            var dead: UInt32 = 0
            var count = 0
            var chars = [UniChar](repeating: 0, count: 8)
            if UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                              OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &count, &chars) == noErr, count > 0 {
                return String(utf16CodeUnits: chars, count: count).uppercased()
            }
        }
        return "[\(keyCode)]"
    }
}

@MainActor
protocol QuickShortcutRegistering: AnyObject {
    var activeShortcut: QuickShortcut? { get }
    var onPress: (() -> Void)? { get set }
    var onRepeat: (() -> Void)? { get set }
    func register(_ shortcut: QuickShortcut?) -> String?
}

/// キー解放はリピートの区切りにだけ使う。Holdの確定はflagsChangedの責務。
nonisolated struct QuickShortcutPressState {
    private(set) var isDown = false
    mutating func press() -> Bool {
        let repeated = isDown
        isDown = true
        return repeated
    }
    mutating func release() { isDown = false }
}

@MainActor
final class GlobalShortcutService: QuickShortcutRegistering {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var identifier: UInt32 = 0
    private(set) var activeShortcut: QuickShortcut?
    var onPress: (() -> Void)?
    var onRepeat: (() -> Void)?
    private var pressState = QuickShortcutPressState()

    isolated deinit { _ = register(nil) }

    func register(_ shortcut: QuickShortcut?) -> String? {
        guard let shortcut else {
            if let reference { UnregisterEventHotKey(reference) }
            reference = nil
            activeShortcut = nil
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            pressState.release()
            return nil
        }
        guard shortcut != activeShortcut else { return nil }
        if let error = shortcut.validationError { return error }
        var symbolicKeys: Unmanaged<CFArray>?
        if CopySymbolicHotKeys(&symbolicKeys) == noErr,
           let keys = symbolicKeys?.takeRetainedValue() as? [[String: Any]],
           keys.contains(where: {
               ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true
               && ($0[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint16Value == shortcut.keyCode
               && ($0[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value == shortcut.modifiers.carbon
           }) {
            return String(localized: "This shortcut is reserved. Choose another combination.")
        }
        if handler == nil {
            var events = [
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
            ]
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                  MemoryLayout<EventHotKeyID>.size, nil, &key)
                return MainActor.assumeIsolated {
                    let service = Unmanaged<GlobalShortcutService>.fromOpaque(context).takeUnretainedValue()
                    guard service.activeShortcut != nil, key.signature == 0x41505153,
                          key.id == service.identifier else { return OSStatus(eventNotHandledErr) }
                    if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                        service.pressState.release()
                    } else if service.pressState.press() {
                        service.onRepeat?()
                    } else {
                        service.onPress?()
                    }
                    return noErr
                }
            }, events.count, &events, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return failure(status) }
        }
        var next: EventHotKeyRef?
        let nextID = identifier &+ 1
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.modifiers.carbon,
                                        EventHotKeyID(signature: 0x41505153, id: nextID), GetApplicationEventTarget(),
                                        OptionBits(kEventHotKeyExclusive), &next)
        guard status == noErr else { return failure(status) }
        // 新しい登録ができるまでは旧割当を残す。
        if let reference { UnregisterEventHotKey(reference) }
        reference = next
        identifier = nextID
        activeShortcut = shortcut
        pressState.release()
        return nil
    }

    private func failure(_ status: OSStatus) -> String {
        String(format: String(localized: "The shortcut could not be registered (error %d). The previous shortcut is kept."), status)
    }
}
