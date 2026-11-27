import SwiftUI
import AppKit

struct QuickSwitcherSettingsSection: View {
    @ObservedObject var controller: QuickSwitcherController
    @ObservedObject private var settings: QuickSwitcherSettingsStore
    init(controller: QuickSwitcherController) {
        self.controller = controller
        self.settings = controller.settings
    }

    var body: some View {
        Section {
            Toggle("Enable global shortcut", isOn: Binding(get: { settings.configuration.enabled }, set: { enabled in
                var value = settings.configuration; value.enabled = enabled; controller.updateConfiguration(value)
            }))
            HStack {
                Text("Shortcut")
                Spacer()
                QuickShortcutRecorder(shortcut: settings.configuration.shortcut, recording: controller.isRecording,
                                      onBegin: controller.beginRecording, onFinish: controller.finishRecording)
                    .frame(width: 140, height: 28)
                Button("Clear") {
                    var value = settings.configuration; value.shortcut = nil; controller.updateConfiguration(value)
                }
                .disabled(settings.configuration.shortcut == nil)
            }
            Picker("Mode", selection: Binding(get: { settings.configuration.mode }, set: { mode in
                var value = settings.configuration; value.mode = mode; controller.updateConfiguration(value)
            })) {
                Text("Toggle").tag(QuickSwitcherConfiguration.Mode.toggle)
                Text("Hold").tag(QuickSwitcherConfiguration.Mode.hold)
            }
            .tint(Theme.ink)
            Text("Toggle stays open until confirmation. Hold opens only when you release the modifiers at the editor step.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.mute)
            Text("Projects hidden from the menu bar are also included. Only the selected editor is opened.")
                .font(Theme.Typography.caption).foregroundStyle(Theme.mute)
            if let notice = controller.registrationNotice ?? settings.notice {
                Label(notice, systemImage: "exclamationmark.triangle").font(Theme.Typography.caption).foregroundStyle(Theme.danger)
            }
            HStack {
                Text(String(format: String(localized: "Active shortcut: %@"), controller.activeShortcutName))
                    .font(Theme.Typography.caption).foregroundStyle(Theme.mute)
                Spacer()
                Button("Restore Default") { controller.updateConfiguration(.initial) }
            }
            if settings.configuration.mode == .hold {
                Text("If system shortcuts or VoiceOver intercept held keys, use Toggle or choose another shortcut.")
                    .font(Theme.Typography.caption).foregroundStyle(Theme.mute)
            }
        } header: { Text("Quick Switcher") }
        .onDisappear { controller.finishRecording() }
    }
}

private struct QuickShortcutRecorder: NSViewRepresentable {
    let shortcut: QuickShortcut?
    let recording: Bool
    let onBegin: () -> Void
    let onFinish: (QuickShortcut?) -> Void

    func makeNSView(context: Context) -> RecorderButton {
        let button = RecorderButton()
        button.bezelStyle = .rounded
        button.target = button
        button.action = #selector(RecorderButton.startRecording)
        return button
    }
    func updateNSView(_ button: RecorderButton, context: Context) {
        button.onBegin = onBegin
        button.onFinish = onFinish
        button.recording = recording
        button.title = recording ? String(localized: "Press shortcut…") : (shortcut?.displayName ?? String(localized: "Record Shortcut…"))
        button.setAccessibilityLabel(String(localized: "Record Quick Switcher shortcut"))
        button.setAccessibilityHelp(String(localized: "Press Escape to cancel recording. Use Clear to remove the shortcut."))
    }
    static func dismantleNSView(_ button: RecorderButton, coordinator: ()) { button.finish(nil) }
}

private final class RecorderButton: NSButton {
    var recording = false
    var onBegin: (() -> Void)?
    var onFinish: ((QuickShortcut?) -> Void)?
    private var observer: NSObjectProtocol?
    override var acceptsFirstResponder: Bool { true }
    @objc func startRecording() {
        window?.makeFirstResponder(self)
        guard !recording else { return }
        recording = true
        onBegin?()
    }
    override func keyDown(with event: NSEvent) {
        if !recording { startRecording(); return }
        if event.keyCode == 53 { finish(nil); return }
        guard !event.isARepeat else { return }
        finish(QuickShortcut(keyCode: event.keyCode, modifiers: .init(event.modifierFlags)))
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording, window?.firstResponder === self, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }
    override func resignFirstResponder() -> Bool { finish(nil); return super.resignFirstResponder() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let window {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(nil) }
            }
        }
    }
    func finish(_ value: QuickShortcut?) {
        guard recording else { return }
        recording = false
        onFinish?(value)
    }
}
