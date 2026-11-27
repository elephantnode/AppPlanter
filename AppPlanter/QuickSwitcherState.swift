import Foundation

/// 候補は既存登録から導出する。セッション外へ選択履歴を保存しない。
struct QuickSwitcherState {
    enum Phase { case hidden, category, app, editor, committing }
    enum Effect: Equatable { case none, cancel, open(UUID, UUID), run(UUID, QuickSwitcherAction) }
    private(set) var phase: Phase = .hidden
    private(set) var sessionID = UUID()
    private(set) var category: AppListSelection = .all
    private(set) var appID: UUID?
    private(set) var editorID: UUID?
    /// エディタの段階で選んでいる操作。エディタとは同時に選ばれない。
    private(set) var action: QuickSwitcherAction?
    /// 選んだアプリに今できる操作。エディタの左に並ぶ。
    private(set) var actions: [QuickSwitcherAction] = []
    private(set) var apps: [DevApp] = []
    private(set) var groups: [AppGroup] = []
    private(set) var editors: [EditorApp] = []
    private(set) var mode: QuickSwitcherConfiguration.Mode = .toggle
    private(set) var holdMask: QuickShortcut.Modifiers = []

    var isSelecting: Bool { phase == .category || phase == .app || phase == .editor }
    var categories: [AppListSelection] {
        [.all] + AppListGrouping.sections(apps: apps, groups: groups).map { section in
            section.group.map { .group($0.id) } ?? .ungrouped
        }
    }
    var categoryApps: [DevApp] { AppListGrouping.apps(in: category, apps: apps, groups: groups) }
    var selectedApp: DevApp? { apps.first { $0.id == appID } }
    var selectedEditor: EditorApp? { editors.first { $0.id == editorID } }

    mutating func begin(apps: [DevApp], groups: [AppGroup], editors: [EditorApp],
                        mode: QuickSwitcherConfiguration.Mode, holdMask: QuickShortcut.Modifiers) {
        self = Self()
        self.apps = apps
        self.groups = groups
        self.editors = editors
        self.mode = mode
        self.holdMask = holdMask.hold
        phase = .category
    }

    mutating func end() { phase = .hidden }

    mutating func select(category value: AppListSelection) {
        guard isSelecting, categories.contains(value), category != value else { return }
        category = value
        appID = nil
        editorID = nil
        action = nil
    }
    mutating func select(app value: UUID) {
        guard isSelecting, categoryApps.contains(where: { $0.id == value }), appID != value else { return }
        appID = value
        editorID = nil
        action = nil
    }
    mutating func select(editor value: UUID) {
        guard isSelecting, editors.contains(where: { $0.id == value }) else { return }
        editorID = value
        action = nil
    }
    mutating func select(action value: QuickSwitcherAction) {
        guard phase == .editor, actions.contains(value) else { return }
        action = value
        editorID = nil
    }

    /// 使える操作を差し替える。選んでいた操作が無くなっても、隣の候補へ勝手に移さない。
    mutating func setActions(_ value: [QuickSwitcherAction]) {
        guard isSelecting, actions != value else { return }
        actions = value
        if let action, !value.contains(action) { self.action = nil }
    }

    mutating func move(_ offset: Int) {
        switch phase {
        case .category:
            if let next = Self.next(in: categories, current: category, offset: offset) { select(category: next) }
        case .app:
            if let next = Self.next(in: categoryApps.map(\.id), current: appID, offset: offset) { select(app: next) }
        case .editor:
            let targets = actions.map(EditorTarget.action) + editors.map { .editor($0.id) }
            let current = action.map(EditorTarget.action) ?? editorID.map(EditorTarget.editor)
            switch Self.next(in: targets, current: current, offset: offset) {
            case .action(let next): select(action: next)
            case .editor(let next): select(editor: next)
            case nil: break
            }
        default: break
        }
    }

    mutating func advance(canOpen: Bool = false) -> Effect {
        switch phase {
        case .category:
            phase = .app
            if appID == nil { appID = categoryApps.first?.id }
        case .app:
            guard appID != nil else { return .none }
            phase = .editor
            // 何もしないまま確定して起動しないよう、操作は自分で選んだときだけ選ばれる。
            if editorID == nil { editorID = editors.first?.id }
        case .editor:
            guard canOpen, let appID else { return .none }
            if let action {
                phase = .committing
                return .run(appID, action)
            }
            guard let editorID else { return .none }
            phase = .committing
            return .open(appID, editorID)
        default: break
        }
        return .none
    }

    mutating func back() {
        if phase == .editor { phase = .app; action = nil }
        else if phase == .app { phase = .category }
    }

    mutating func released(modifiers: QuickShortcut.Modifiers, canOpen: Bool) -> Effect {
        guard isSelecting, mode == .hold, !modifiers.isSuperset(of: holdMask) else { return .none }
        guard phase == .editor, canOpen else { end(); return .cancel }
        return advance(canOpen: true)
    }

    /// 変更前後のIDと起動先を比較する。隣の候補へ勝手に差し替えない。
    mutating func reconcile(apps: [DevApp], groups: [AppGroup], editors: [EditorApp]) -> Bool {
        guard isSelecting else { return true }
        if case .group(let id) = category, !groups.contains(where: { $0.id == id }) { end(); return false }
        if let old = selectedApp {
            guard let new = apps.first(where: { $0.id == old.id }), new.groupID == old.groupID,
                  new.workingDirectory == old.workingDirectory else { end(); return false }
            // 実行する内容が変わったら、見えていたものと違うコマンドを動かさない。
            if action != nil, new.shellCommand != old.shellCommand || new.localURL != old.localURL { end(); return false }
        }
        if let old = selectedEditor {
            guard let new = editors.first(where: { $0.id == old.id }), new.appPath == old.appPath,
                  new.openScript == old.openScript else { end(); return false }
        }
        self.apps = apps
        self.groups = groups
        self.editors = editors
        return true
    }

    private enum EditorTarget: Equatable { case action(QuickSwitcherAction), editor(UUID) }

    private static func next<T: Equatable>(in values: [T], current: T?, offset: Int) -> T? {
        guard !values.isEmpty else { return nil }
        let index = current.flatMap { values.firstIndex(of: $0) } ?? (offset > 0 ? -1 : 0)
        return values[((index + offset) % values.count + values.count) % values.count]
    }
}
