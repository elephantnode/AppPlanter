import SwiftUI
import AppKit
import Combine

@MainActor
final class QuickSwitcherController: ObservableObject {
    typealias OpenEditor = @MainActor (DevApp, EditorApp, @escaping @MainActor (String) -> Void) -> Void
    @Published private(set) var state = QuickSwitcherState()
    @Published private(set) var isRecording = false
    @Published private(set) var registrationNotice: String?
    let settings: QuickSwitcherSettingsStore
    var onManage: ((MainTab) -> Void)?
    var onSettings: (() -> Void)?
    var onTerms: (() -> Void)?
    private let shortcuts: QuickShortcutRegistering
    private let openEditor: OpenEditor
    private let reportError: @MainActor (String) -> Void
    private let validateFolder: @MainActor (String) -> Bool
    private let presentsPanel: Bool
    private let allowsRegistration: Bool
    private var panel: QuickSwitcherPanel?
    private var apps: AppRegistryStore?
    private var groups: GroupRegistryStore?
    private var editors: EditorRegistryStore?
    private var runtime: QuickSwitcherRuntime?
    private var hasTerms = false
    private var subscriptions = Set<AnyCancellable>()
    private var terminationObserver: NSObjectProtocol?
    private var availableEditors: Set<UUID> = []
    private var icons: [UUID: NSImage] = [:]
    private let isEditorAvailable: @MainActor (EditorApp) -> Bool
    private var candidateFocus = true
    private var isStopped = false
    private let readModifiers: @MainActor () -> QuickShortcut.Modifiers?

    init(settings: QuickSwitcherSettingsStore? = nil,
         shortcuts: QuickShortcutRegistering? = nil, presentsPanel: Bool = true,
         allowsRegistration: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil && NSClassFromString("XCTestCase") == nil,
         validateFolder: @escaping @MainActor (String) -> Bool = QuickSwitcherController.folderIsAccessible,
         isEditorAvailable: @escaping @MainActor (EditorApp) -> Bool = EditorOpener.isInstalled,
         readModifiers: @escaping @MainActor () -> QuickShortcut.Modifiers? = { .init(NSEvent.modifierFlags) },
         openEditor: @escaping OpenEditor = { app, editor, error in EditorOpener.open(app: app, in: editor, onError: error) },
         reportError: @escaping @MainActor (String) -> Void = QuickSwitcherController.showError) {
        self.settings = settings ?? QuickSwitcherSettingsStore()
        self.shortcuts = shortcuts ?? GlobalShortcutService()
        self.presentsPanel = presentsPanel
        self.allowsRegistration = allowsRegistration
        self.validateFolder = validateFolder
        self.isEditorAvailable = isEditorAvailable
        self.readModifiers = readModifiers
        self.openEditor = openEditor
        self.reportError = reportError
        self.shortcuts.onPress = { [weak self] in self?.invoke(fromShortcut: true) }
        self.shortcuts.onRepeat = { [weak self] in
            guard let self, self.state.isSelecting else { return }
            self.invoke(fromShortcut: true)
        }
    }

    func connect(apps: AppRegistryStore, groups: GroupRegistryStore, editors: EditorRegistryStore,
                 settings: SettingsStore, runtime: QuickSwitcherRuntime? = nil) {
        guard !isStopped, self.apps == nil else { return }
        attach(apps: apps, groups: groups, editors: editors, runtime: runtime)
        settings.$hasAcceptedTerms.sink { [weak self] accepted in self?.setTermsAccepted(accepted) }.store(in: &subscriptions)
        terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    /// テストも同じストア購読を使う。SettingsStoreの実OS照会は必要にしない。
    func attach(apps: AppRegistryStore, groups: GroupRegistryStore, editors: EditorRegistryStore, runtime: QuickSwitcherRuntime? = nil) {
        guard !isStopped, self.apps == nil else { return }
        self.runtime = runtime
        // 変更の通知は値が変わる前に届くことがあるので、変わった後に読み直す。
        runtime?.changes.receive(on: RunLoop.main).sink { [weak self] in self?.refreshActions() }.store(in: &subscriptions)
        self.apps = apps
        self.groups = groups
        self.editors = editors
        Publishers.CombineLatest3(apps.$apps, groups.$groups, editors.$editors)
            .sink { [weak self] apps, groups, editors in
                guard let self, self.state.isSelecting else { return }
                if !self.state.reconcile(apps: apps, groups: groups, editors: editors) { self.cancel() }
                else {
                    self.prepareEditorPresentation(editors)
                    self.refreshActions()
                }
            }.store(in: &subscriptions)
    }

    func setTermsAccepted(_ accepted: Bool) {
        guard !isStopped else { return }
        hasTerms = accepted
        if !accepted { cancel() }
        refreshRegistration()
    }

    func updateConfiguration(_ value: QuickSwitcherConfiguration) {
        guard !isStopped else { return }
        cancel()
        if let error = value.validationError { registrationNotice = error; return }
        let key = hasTerms && allowsRegistration && !isRecording && value.enabled ? value.shortcut : nil
        if let error = shortcuts.register(key) { registrationNotice = error; return }
        settings.save(value)
        settings.notice = nil
        registrationNotice = nil
    }

    private func refreshRegistration() {
        let config = settings.configuration
        registrationNotice = shortcuts.register(hasTerms && allowsRegistration && !isRecording && config.enabled ? config.shortcut : nil)
    }

    func registrationImportWarning() {
        registrationNotice = String(localized: "The backup's Quick Switcher settings are invalid. Your current shortcut and mode are kept.")
    }

    func applyImportedPreferences(_ preferences: SettingsArchive.Preferences?) {
        guard let preferences else { return }
        if preferences.quickSwitcherWasInvalid { registrationImportWarning() }
        else if let value = preferences.quickSwitcher { updateConfiguration(value) }
    }

    func beginRecording() {
        guard !isStopped else { return }
        cancel()
        isRecording = true
        registrationNotice = shortcuts.register(nil)
    }
    func finishRecording(_ shortcut: QuickShortcut? = nil) {
        guard isRecording else { return }
        isRecording = false
        if let shortcut {
            var value = settings.configuration
            value.shortcut = shortcut
            // 記録のため解除した旧割当を先に復元して、登録失敗で失わないようにする。
            refreshRegistration()
            updateConfiguration(value)
        } else { refreshRegistration() }
    }

    var activeShortcutName: String {
        shortcuts.activeShortcut?.displayName ?? String(localized: "Not registered")
    }

    func invoke(fromShortcut: Bool) {
        guard !isStopped, !isRecording else { return }
        if fromShortcut {
            guard allowsRegistration, settings.configuration.enabled, shortcuts.activeShortcut != nil else { return }
        }
        guard hasTerms else { if !fromShortcut { onTerms?() }; return }
        guard !presentsPanel || !Self.hasBlockingWindow else { return }
        if state.isSelecting {
            // Tabをトリガーにしても逆移動はShiftで判定する。
            let reverse = shortcuts.activeShortcut?.keyCode == 48 && NSEvent.modifierFlags.contains(.shift)
            if let panel, !panel.isCandidateFocused, shortcuts.activeShortcut?.keyCode == 48 {
                panel.focusControls(backward: reverse)
                return
            }
            state.move(reverse ? -1 : 1)
            return
        }
        guard state.phase == .hidden, let apps, let groups, let editors else { return }
        if let failure = apps.persistenceError ?? groups.persistenceError ?? editors.persistenceError {
            reportError(failure.message)
            return
        }
        let config = settings.configuration
        let mode: QuickSwitcherConfiguration.Mode = fromShortcut ? config.mode : .toggle
        let mask = fromShortcut ? (shortcuts.activeShortcut?.modifiers.hold ?? []) : []
        state.begin(apps: apps.apps, groups: groups.groups, editors: editors.editors, mode: mode, holdMask: mask)
        candidateFocus = true
        prepareEditorPresentation(editors.editors)
        guard presentsPanel else { return }
        let panel = self.panel ?? QuickSwitcherPanel()
        self.panel = panel
        let session = state.sessionID
        panel.onKey = { [weak self] event in self?.handleKey(event, session: session) ?? false }
        panel.onFlags = { [weak self] flags in self?.modifiersChanged(QuickShortcut.Modifiers(flags), session: session) }
        panel.onCancel = { [weak self] in self?.cancel(session: session) }
        panel.present(AnyView(QuickSwitcherView(controller: self)))
        // パネル表示より前に修飾キーが解放されていたら確定せず閉じる。
        if mode == .hold && (!panel.isKeyWindow || !Self.isHoldActive(mask: mask, modifiers: readModifiers())) { cancel() }
    }

    private func prepareEditorPresentation(_ editors: [EditorApp]) {
        availableEditors = Set(editors.filter(isEditorAvailable).map(\.id))
        // キー選択のたびにNSWorkspaceやディスクへ問い合わせない。
        for editor in editors where editor.icon == nil && icons[editor.id] == nil {
            if presentsPanel, let image = EditorOpener.appIcon(for: editor) { icons[editor.id] = image }
        }
        icons = icons.filter { id, _ in editors.contains { $0.id == id } }
    }
    func icon(for editor: EditorApp) -> NSImage? { icons[editor.id] }
    func isAvailable(_ editor: EditorApp) -> Bool { availableEditors.contains(editor.id) }
    private func refreshActions() {
        guard state.isSelecting else { return }
        state.setActions(state.selectedApp.flatMap { runtime?.actions($0) } ?? [])
    }
    var canOpen: Bool {
        if let action = state.action { return state.actions.contains(action) }
        return state.selectedApp != nil && state.selectedEditor.map { isAvailable($0) && (!$0.isCommandOnly || $0.effectiveOpenScript != nil) } == true
    }

    func move(_ offset: Int) { state.move(offset) }
    func back() { state.back() }
    func select(category: AppListSelection) { state.select(category: category) }
    func select(app: UUID) { state.select(app: app) }
    func select(editor: UUID) { state.select(editor: editor) }
    func select(action: QuickSwitcherAction) { state.select(action: action) }
    func advance() {
        refreshActions()
        perform(state.advance(canOpen: canOpen))
    }
    func modifiersChanged(_ modifiers: QuickShortcut.Modifiers, session: UUID) {
        guard state.sessionID == session else { return }
        refreshActions()
        perform(state.released(modifiers: modifiers, canOpen: canOpen))
    }

    func cancel(session: UUID? = nil, restoringFocus: Bool = false) {
        guard session == nil || session == state.sessionID else { return }
        state.end()
        panel?.dismiss(restoringFocus: restoringFocus)
        icons = [:]
    }
    func manage(_ tab: MainTab) { cancel(); onManage?(tab) }
    func showSettings() { cancel(); onSettings?() }
    func stop() {
        isStopped = true
        cancel()
        isRecording = false
        subscriptions.removeAll()
        shortcuts.onPress = nil
        shortcuts.onRepeat = nil
        _ = shortcuts.register(nil)
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        terminationObserver = nil
    }

    static func isHoldActive(mask: QuickShortcut.Modifiers, modifiers: QuickShortcut.Modifiers?) -> Bool {
        guard !mask.hold.isEmpty, let modifiers else { return false }
        return modifiers.isSuperset(of: mask.hold)
    }

    private func perform(_ effect: QuickSwitcherState.Effect) {
        switch effect {
        case .none: break
        case .cancel: cancel()
        case .run(let appID, let action):
            // 表示中に状態が変わることがあるので、今もその操作ができるかを確かめ直す。
            guard let app = apps?.apps.first(where: { $0.id == appID }),
                  state.categoryApps.contains(where: { $0.id == appID }),
                  let runtime, runtime.actions(app).contains(action),
                  !action.startsProcess || validateFolder(app.workingDirectory) else {
                cancelAsUnavailable()
                return
            }
            cancel()
            runtime.perform(action, app)
        case .open(let appID, let editorID):
            // 表示スナップショットではなく、最新ストアから実体を引き直す。
            guard let app = apps?.apps.first(where: { $0.id == appID }),
                  let editor = editors?.editors.first(where: { $0.id == editorID }),
                  state.categoryApps.contains(where: { $0.id == appID }),
                  isEditorAvailable(editor), (!editor.isCommandOnly || editor.effectiveOpenScript != nil),
                  validateFolder(app.workingDirectory) else {
                cancelAsUnavailable()
                return
            }
            cancel()
            openEditor(app, editor, reportError)
        }
    }

    /// 選んだアプリやエディタが使えなくなっていたときは、何も実行せずに閉じて知らせる。
    private func cancelAsUnavailable() {
        let path = state.selectedApp?.workingDirectory ?? ""
        cancel()
        reportError(String(format: String(localized: "The project or editor is unavailable. Check its settings and working directory.\n%@"), path))
    }

    func handleKey(_ event: NSEvent, session: UUID) -> Bool {
        guard state.sessionID == session, state.isSelecting else { return false }
        let raw = QuickShortcut.Modifiers(event.modifierFlags)
        // VoiceOverの修飾キーをナビゲーションとして一括消費しない。
        if NSWorkspace.shared.isVoiceOverEnabled && raw.isSuperset(of: [.control, .option]) { return false }
        let flags = state.mode == .hold ? raw.subtracting(state.holdMask) : raw
        if event.keyCode == 53 { cancel(restoringFocus: true); return true }
        if event.keyCode == 97 || (event.keyCode == 48 && flags.subtracting(.shift) == .control) {
            guard !event.isARepeat else { return true }
            candidateFocus = !(panel?.isCandidateFocused ?? candidateFocus)
            if candidateFocus { panel?.focusCandidates() } else { panel?.focusControls(backward: flags.contains(.shift)) }
            return true
        }
        guard panel?.isCandidateFocused ?? candidateFocus else {
            if event.keyCode == 48 && flags.subtracting(.shift).isEmpty {
                panel?.focusControls(backward: flags.contains(.shift))
                return true
            }
            return false
        }
        // 登録した入力はCarbonだけが処理する。ローカル側の重複を防ぐ。
        if let shortcut = shortcuts.activeShortcut, shortcut.keyCode == event.keyCode, shortcut.modifiers == raw { return true }
        guard flags.subtracting(.shift).isEmpty else { return false }
        switch event.keyCode {
        case 48: move(flags.contains(.shift) ? -1 : 1)
        case 123: move(-1)
        case 124: move(1)
        case 125: if !event.isARepeat && state.phase != .editor { advance() }
        case 126: if !event.isARepeat { back() }
        case 36, 76: if !event.isARepeat { advance() }
        default: return false
        }
        return true
    }

    static var hasBlockingWindow: Bool {
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
    }
    static func folderIsAccessible(_ path: String) -> Bool {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
            && FileManager.default.isReadableFile(atPath: path) && FileManager.default.isExecutableFile(atPath: path)
    }
    static func showError(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = String(localized: "Could not open editor")
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
