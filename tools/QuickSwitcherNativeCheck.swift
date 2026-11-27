import SwiftUI
import AppKit
@testable import AppPlanter

/// 本番Appを起動せず、実NSPanelと既存Controllerの接続だけを検証する。
/// イベントは自プロセスのコールバックへ渡す。物理キー入力の検証とは区別する。
@main
struct QuickSwitcherNativeCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        let driver = NativeCheckDriver()
        app.delegate = driver
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(driver) {}
    }
}

@MainActor
private final class NativeCheckDriver: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKitの起動完了後に、ウィンドウのない常駐状態から試す。
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let status = NativeCheck().run()
            fflush(stdout)
            exit(status)
        }
    }
}

@MainActor
private final class NativeCheck {
    private var failures = 0
    private var launches = 0
    private var input: QuickShortcut.Modifiers? = .option

    func run() -> Int32 {
        let defaults = MemoryDefaults()
        let apps = AppRegistryStore(defaults: defaults)
        let groups = GroupRegistryStore(defaults: defaults)
        let editors = EditorRegistryStore(defaults: defaults)
        apps.apps = [DevApp(name: "Native fixture", workingDirectory: "/Preview/Project", shellCommand: "")]
        editors.editors = [EditorApp(name: "Fake editor", appPath: "", shortLabel: "F", openScript: "fixture-only")]
        let shortcut = FakeShortcut()
        let controller = QuickSwitcherController(settings: QuickSwitcherSettingsStore(defaults: defaults),
            shortcuts: shortcut, presentsPanel: true, allowsRegistration: true,
            validateFolder: { _ in true }, isEditorAvailable: { _ in true }, readModifiers: { [unowned self] in input },
            openEditor: { [unowned self] _, _, _ in launches += 1 }, reportError: { [unowned self] message in check(false, message) })
        controller.attach(apps: apps, groups: groups, editors: editors)
        controller.setTermsAccepted(true)
        var config = controller.settings.configuration
        config.mode = .hold
        controller.updateConfiguration(config)

        shortcut.onPress?()
        guard let panel = NSApp.keyWindow as? QuickSwitcherPanel else {
            print("FAIL: panel did not become key")
            controller.stop()
            return 1
        }
        check(panel.isMonitoringInput && panel.presentationID != nil, "panel installs session observers")
        let firstID = panel.presentationID
        let oldCancel = panel.onCancel
        key(125, flags: .option, panel: panel)
        check(controller.state.phase == .app, "held Down advances exactly one level")
        panel.onFlags?(.option)
        check(panel.isVisible && controller.state.phase == .app, "holding Option keeps panel open")
        key(36, flags: .option, panel: panel)
        check(controller.state.phase == .editor, "held Return reaches editors")
        panel.onFlags?([])
        check(launches == 1 && !panel.isVisible, "editor modifier release delegates once and hides")
        check(!panel.isMonitoringInput && panel.presentationID == nil, "commit removes local observers")
        shortcut.onRepeat?()
        panel.onFlags?([])
        check(controller.state.phase == .hidden && launches == 1, "late repeat and release do not reopen or relaunch")

        shortcut.onPress?()
        check(panel.presentationID != firstID, "new presentation gets a new identity")
        oldCancel?()
        check(controller.state.phase == .category && panel.isVisible, "old cancellation cannot close new session")
        panel.onFlags?([])
        check(controller.state.phase == .hidden && launches == 1, "category release cancels without launch")

        shortcut.onPress?()
        key(125, flags: .option, panel: panel)
        panel.onFlags?([])
        check(controller.state.phase == .hidden && launches == 1, "app release cancels without launch")

        shortcut.onPress?()
        key(125, flags: .option, panel: panel)
        key(36, flags: .option, panel: panel)
        key(36, flags: .option, panel: panel)
        panel.onFlags?([])
        check(launches == 2 && !panel.isVisible, "Return followed by release delegates only once")

        input = nil
        shortcut.onPress?()
        check(!panel.isVisible && !panel.isMonitoringInput && launches == 2, "unknown initial modifiers fail closed")
        input = []
        shortcut.onPress?()
        check(!panel.isVisible && launches == 2, "release before presentation fails closed")
        input = .option

        for _ in 0..<100 {
            controller.invoke(fromShortcut: false)
            check(NSApp.keyWindow === panel, "panel reused as key window")
            controller.cancel()
            check(!panel.isMonitoringInput && panel.contentView == nil, "cancel releases session resources")
        }
        check(NSApp.windows.filter { $0 is QuickSwitcherPanel }.count == 1, "100 sessions keep one panel")
        controller.stop()
        check(shortcut.activeShortcut == nil && shortcut.onPress == nil && shortcut.onRepeat == nil, "stop removes registration and callbacks")

        // 登録だけを実OSで行う。キー入力やエディタ起動は実行しない。
        let candidate = QuickShortcut(keyCode: 40, modifiers: [.control, .option, .shift])
        var service: GlobalShortcutService? = GlobalShortcutService()
        if let error = service?.register(candidate) {
            print("SKIP: native registration/deinit check: \(error)")
        } else {
            service = nil
            let replacement = GlobalShortcutService()
            check(replacement.register(candidate) == nil, "deinit releases exclusive native registration")
            _ = replacement.register(nil)
        }
        print("Native Quick Switcher checks: \(failures == 0 ? "PASS" : "FAIL") (\(failures) failures)")
        print("Physical hotkeys, held hardware modifiers, Spaces, and real editor activation are not covered.")
        return failures == 0 ? 0 : 1
    }

    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags, panel: QuickSwitcherPanel) {
        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else {
            check(false, "create test key event")
            return
        }
        check(panel.onKey?(event) == true, "panel consumes expected navigation key")
    }
    private func check(_ condition: Bool, _ message: String) {
        if !condition { failures += 1; print("FAIL: \(message)") }
    }
}

@MainActor
private final class FakeShortcut: QuickShortcutRegistering {
    var activeShortcut: QuickShortcut?
    var onPress: (() -> Void)?
    var onRepeat: (() -> Void)?
    func register(_ shortcut: QuickShortcut?) -> String? { activeShortcut = shortcut; return nil }
}
private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { lock.withLock { values[key] } }
    override func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    override func set(_ value: Any?, forKey key: String) { lock.withLock { values[key] = value } }
}
