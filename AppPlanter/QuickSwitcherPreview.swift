#if DEBUG || DESIGN_SNAPSHOT
import SwiftUI
import Combine

/// 登録・OS権限・実起動を伴わない、本番と同じ表示のfixture。
struct QuickSwitcherPreview: View {
    @StateObject private var controller: QuickSwitcherController
    init(stage: QuickSwitcherState.Phase = .editor, many: Bool = false, empty: Bool = false, mode: QuickSwitcherConfiguration.Mode = .toggle) {
        _controller = StateObject(wrappedValue: Self.makeController(stage: stage, many: many, empty: empty, mode: mode))
    }
    var body: some View { QuickSwitcherView(controller: controller).frame(width: QuickSwitcherPanel.contentSize.width, height: QuickSwitcherPanel.contentSize.height) }

    static func makeController(stage: QuickSwitcherState.Phase = .editor, many: Bool = false, empty: Bool = false,
                               mode: QuickSwitcherConfiguration.Mode = .toggle, presentsPanel: Bool = false, startsSession: Bool = true,
                               usesGlobalShortcut: Bool = false, actions: [QuickSwitcherAction] = [.startAndOpen, .start], onOpen: @escaping QuickSwitcherController.OpenEditor = { _, _, _ in }) -> QuickSwitcherController {
        let defaults = QuickPreviewDefaults()
        let apps = AppRegistryStore(defaults: defaults)
        let groups = GroupRegistryStore(defaults: defaults)
        let editors = EditorRegistryStore(defaults: defaults)
        let work = AppGroup(name: "Development / 開発")
        groups.groups = [work, AppGroup(name: "Personal / 個人"), AppGroup(name: "Empty group / 空のグループ")]
        if !empty {
            apps.apps = (0..<(many ? 24 : 3)).map { index in
                DevApp(name: index == 0 ? "AppPlanter / アプリの開発" : "Project \(index + 1)",
                       workingDirectory: "/Preview/Projects/日本語と空白を含むパス/Project \(index + 1)", shellCommand: "npm run dev", groupID: work.id)
            }
            editors.editors = (0..<(many ? 23 : 3)).map { index in
                EditorApp(name: ["Visual Studio Code", "Grok Build", "Command / コマンド"][index % 3] + (index > 2 ? " \(index + 1)" : ""),
                          appPath: "", shortLabel: "\(index + 1)", openScript: "fixture-only")
            }
        }
        let settings = QuickSwitcherSettingsStore(defaults: defaults)
        let controller = QuickSwitcherController(settings: settings, shortcuts: usesGlobalShortcut ? GlobalShortcutService() : QuickPreviewShortcut(), presentsPanel: presentsPanel,
                                                allowsRegistration: true, validateFolder: { _ in true }, isEditorAvailable: { _ in true },
                                                openEditor: onOpen, reportError: { _ in })
        controller.attach(apps: apps, groups: groups, editors: editors,
                          runtime: QuickSwitcherRuntime(actions: { _ in actions }, perform: { _, _ in }, changes: Empty().eraseToAnyPublisher()))
        controller.setTermsAccepted(true)
        var config = settings.configuration; config.mode = mode; controller.updateConfiguration(config)
        guard startsSession else { return controller }
        controller.invoke(fromShortcut: mode == .hold)
        if stage == .app || stage == .editor { controller.advance() }
        if stage == .editor { controller.advance() }
        return controller
    }
}

private nonisolated final class QuickPreviewDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}
private final class QuickPreviewShortcut: QuickShortcutRegistering {
    var activeShortcut: QuickShortcut?
    var onPress: (() -> Void)?
    var onRepeat: (() -> Void)?
    func register(_ shortcut: QuickShortcut?) -> String? { activeShortcut = shortcut; return nil }
}

#if DEBUG
#Preview("Quick Switcher · editor · dark") { QuickSwitcherPreview().preferredColorScheme(.dark) }
#Preview("Quick Switcher · group · light") { QuickSwitcherPreview(stage: .category).preferredColorScheme(.light) }
#Preview("Quick Switcher · many · hold") { QuickSwitcherPreview(many: true, mode: .hold).preferredColorScheme(.dark) }
#Preview("Quick Switcher · empty") { QuickSwitcherPreview(stage: .app, empty: true).preferredColorScheme(.light) }
#endif
#endif
