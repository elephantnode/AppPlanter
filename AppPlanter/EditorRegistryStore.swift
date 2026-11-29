import Foundation
import Combine

@MainActor
final class EditorRegistryStore: ObservableObject {
    @Published var editors: [EditorApp] = [] {
        didSet {
            // 読み込み中の代入で、読めなかった元データを空配列で上書きしないようにする。
            guard !isLoading else { return }
            save()
        }
    }

    @Published var preferredTerminal: EditorApp? {
        didSet {
            guard !isLoading else { return }
            saveTerminal()
        }
    }

    @Published var persistenceError: AppLaunchAlertInfo?

    private let defaults: UserDefaults
    private let userDefaultsKey = "registeredEditorApps"
    private let terminalDefaultsKey = "preferredTerminalApp"
    private var isLoading = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
        loadTerminal()
    }

    func setTerminal(_ terminal: EditorApp) {
        preferredTerminal = terminal
    }

    func clearTerminal() {
        preferredTerminal = nil
    }

    func add(_ editor: EditorApp) {
        editors.append(editor)
    }

    func update(_ editor: EditorApp) {
        guard let index = index(of: editor) else { return }
        editors[index] = editor
    }

    func remove(_ editor: EditorApp) {
        editors.removeAll { $0.id == editor.id }
    }

    /// つまみでの並び替え。アプリと同じく `AppOrdering` に任せる。
    /// `sectionIDs` は一覧に描いた順（エディタは区切りが無いので全件）。
    func move(from source: IndexSet, to destination: Int, within sectionIDs: [UUID]) {
        let reordered = AppOrdering.moving(editors, from: source, to: destination, within: sectionIDs)
        guard reordered != editors else { return }
        editors = reordered
    }

    func moveUp(_ editor: EditorApp) {
        guard canMoveUp(editor), let index = index(of: editor) else { return }
        editors.swapAt(index, index - 1)
    }

    func moveDown(_ editor: EditorApp) {
        guard canMoveDown(editor), let index = index(of: editor) else { return }
        editors.swapAt(index, index + 1)
    }

    func canMoveUp(_ editor: EditorApp) -> Bool {
        guard let index = index(of: editor) else { return false }
        return index > 0
    }

    func canMoveDown(_ editor: EditorApp) -> Bool {
        guard let index = index(of: editor) else { return false }
        return index < editors.count - 1
    }

    /// 登録済みの中での位置。編集中のコピーでも id で引き直す。
    private func index(of editor: EditorApp) -> Int? {
        editors.firstIndex { $0.id == editor.id }
    }

    private func load() {
        isLoading = true
        defer { isLoading = false }

        let loaded = RegistryPersistence.load(
            [EditorApp].self, forKey: userDefaultsKey, from: defaults,
            failureSummary: String(localized: "Failed to load editor settings.")
        )
        editors = loaded.value ?? []
        if let alert = loaded.alert { persistenceError = alert }
    }

    private func save() {
        if let alert = RegistryPersistence.save(editors, forKey: userDefaultsKey, to: defaults, failureMessage: {
            String(format: String(localized: "Failed to save editor settings.\n\n%@"), $0)
        }) {
            persistenceError = alert
        }
    }

    private func loadTerminal() {
        isLoading = true
        defer { isLoading = false }

        let loaded = RegistryPersistence.load(
            EditorApp.self, forKey: terminalDefaultsKey, from: defaults,
            failureSummary: String(localized: "Failed to load terminal settings.")
        )
        // 読めなかったときは未設定のまま。元データは UserDefaults に残る
        if let terminal = loaded.value { preferredTerminal = terminal }
        if let alert = loaded.alert { persistenceError = alert }
    }

    private func saveTerminal() {
        guard let terminal = preferredTerminal else {
            defaults.removeObject(forKey: terminalDefaultsKey)
            return
        }
        if let alert = RegistryPersistence.save(terminal, forKey: terminalDefaultsKey, to: defaults, failureMessage: {
            String(format: String(localized: "Failed to save terminal settings.\n\n%@"), $0)
        }) {
            persistenceError = alert
        }
    }
}
