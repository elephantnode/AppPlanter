import SwiftUI
import AppKit

// タブ識別子 — 複数の View から参照するためトップレベルで定義
enum MainTab: Hashable, CaseIterable {
    case apps
    case editors
    case logs
    case ports
    case hosts
    /// 開発の応援。アイコン列では、ヘルプの下（いちばん下）に置く。開いてもブラウザは開かず、画面のボタンで開く。
    case support
    /// アイコン列では、ほかのタブと分けて下端に置く。
    case settings

    /// アイコン列の上側に並べるタブ。
    static let primary: [MainTab] = allCases.filter { $0 != .settings && $0 != .support }

    var title: String {
        switch self {
        case .apps: String(localized: "Apps")
        case .editors: String(localized: "Editors")
        case .logs: String(localized: "Logs")
        case .ports: String(localized: "Ports")
        case .hosts: String(localized: "Hosts")
        case .support: String(localized: "Support Development")
        case .settings: String(localized: "Settings")
        }
    }

    var systemImage: String {
        switch self {
        case .apps: "square.grid.2x2"
        case .editors: "chevron.left.forwardslash.chevron.right"
        case .logs: "list.bullet.rectangle"
        case .ports: "number.sign"
        case .hosts: "globe"
        case .support: "heart"
        case .settings: "gearshape"
        }
    }

    /// ⌘1〜⌘5 で切り替える。設定の ⌘, はアプリメニュー（AppCommands）が受け持つ。
    var shortcut: KeyEquivalent? {
        switch self {
        case .apps: "1"
        case .editors: "2"
        case .logs: "3"
        case .ports: "4"
        case .hosts: "5"
        case .support, .settings: nil
        }
    }
}

struct ContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject var appStore: AppRegistryStore
    @EnvironmentObject var processManager: ProcessManager
    @EnvironmentObject var editorStore: EditorRegistryStore
    @EnvironmentObject var portManager: PortManager
    @EnvironmentObject var groupStore: GroupRegistryStore
    @EnvironmentObject var urlRouter: URLCommandRouter
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var helperManager: HostsHelperManager
    @ObservedObject private var navigator = MainWindowNavigator.shared

    @State private var editingApp: DevApp?
    @State private var isShowingNewAppSheet = false
    @State private var isShowingNewEditorSheet = false
    @State private var appToDelete: DevApp?
    @State private var selectedTab: MainTab = .apps
    /// 別のタブへ移っても、最後に見ていた設定の区分を保つ。
    @State private var settingsPane: SettingsPane = .general

    init(initialTab: MainTab = .apps) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        HStack(spacing: 0) {
            NavigationRail(selectedTab: $selectedTab)

            VStack(spacing: 0) {
                headerView
                tabContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(Theme.Space.window)
            .background(CanvasBackground())
        }
        .font(colorScheme == .dark ? Theme.Typography.body : nil)
        .foregroundStyle(colorScheme == .dark ? Theme.ink : Color.primary)
        .frame(minWidth: Theme.Metrics.minimumWindowWidth, minHeight: Theme.Metrics.minimumWindowHeight)
        .sheet(item: $editingApp) { app in
            EditDevAppSheet(originalApp: app) { updatedApp in
                appStore.update(updatedApp)
            }
        }
        .sheet(isPresented: $isShowingNewAppSheet) {
            EditDevAppSheet(originalApp: nil) { newApp in
                appStore.add(newApp)
            }
        }
        // .app を選ぶだけでなく、コマンドだけのエディタも登録できるようシートから始める。
        // .app を選んだときのプリセット適用はシートの Browse が行う。
        .sheet(isPresented: $isShowingNewEditorSheet) {
            EditorEditSheet(originalEditor: nil) { newEditor in
                editorStore.add(newEditor)
            }
        }
        // appplanter:// で届いた登録要求。URL スキームは Web ページからも叩けるので、
        // 内容を見せて人が承認するこのシートが唯一の防壁になる。
        .sheet(item: $urlRouter.pendingDraft, onDismiss: { urlRouter.draftDismissed() }) { draft in
            EditDevAppSheet(originalApp: nil, draft: draft) { newApp in
                appStore.add(newApp)
                // AI エージェントからの依頼なら、追加したことを伝える（get_request で見える）。
                urlRouter.draftAdded(draft, appID: newApp.id)
            }
        }
        .alert(item: $urlRouter.errorAlert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .alert(item: $processManager.launchAlert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .alert(item: $appStore.persistenceError) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .alert(item: $editorStore.persistenceError) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .alert(item: $groupStore.persistenceError) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .alert(item: $hostsStore.persistenceError) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        // hosts の切り替え（Hosts タブ・Apps タブのトグル）の失敗。編集シートは自前で表示するのでここには来ない。
        .alert(
            "Could not update /etc/hosts",
            isPresented: $hostsStore.lastFailure.isPresent()
        ) {
            Button("OK") { hostsStore.lastFailure = nil }
        } message: {
            if let failure = hostsStore.lastFailure {
                Text(failure.message { $0.displayName(apps: appStore.apps, configuration: hostsStore.configuration) })
            }
        }
        // メニューバーなど、メイン画面の外から表示するタブを指定された場合。
        // $requestedTab の購読は代入の途中で届き、ここでの nil が代入に上書きされて要求が残り得るので、onChange で受ける。
        .onChange(of: navigator.requestedTab, initial: true) { _, tab in
            guard let tab else { return }
            selectedTab = tab
            if let pane = navigator.takeSettingsPane(), tab == .settings { settingsPane = pane }
            navigator.requestedTab = nil
        }
        .confirmationDialog(
            "Delete this app?",
            isPresented: $appToDelete.isPresent(),
            titleVisibility: .visible
        ) {
            if let app = appToDelete {
                Button("Delete", role: .destructive) {
                    appStore.remove(app)
                    // アプリのドメインも消す。有効なら /etc/hosts からも取り除く。
                    Task { await hostsStore.removeApp(app.id) }
                    appToDelete = nil
                }
                Button("Cancel", role: .cancel) {
                    appToDelete = nil
                }
            }
        } message: {
            if let app = appToDelete {
                Text("This will permanently delete \"\(app.name)\". This action cannot be undone.")
            }
        }
    }

    /// 選んだタブの中身。左端のアイコン列（NavigationRail）で切り替える。
    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .apps:
            AppsTabView(
                editingApp: $editingApp,
                isShowingNewAppSheet: $isShowingNewAppSheet,
                appToDelete: $appToDelete,
                selectedTab: $selectedTab
            )
        case .editors:
            EditorsTabView(onAddEditor: { isShowingNewEditorSheet = true })
        case .logs:
            LogsTabView()
        case .ports:
            PortsTabView(selectedTab: $selectedTab)
        case .hosts:
            HostsTabView()
        case .support:
            SupportTabView()
        case .settings:
            SettingsTabView(selection: $settingsPane)
        }
    }

    private var headerView: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(selectedTab.title)
                    .font(colorScheme == .dark ? Theme.Typography.title : .system(size: 24, weight: .bold, design: .rounded))

                let running = processManager.runningAppNames()
                if running.isEmpty {
                    StatusPill(title: String(localized: "No app running"), color: Theme.mute)
                } else {
                    StatusPill(
                        title: String(format: String(localized: "Running: %@"), running.joined(separator: ", ")),
                        color: Theme.success
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
                }
            }

            Spacer()

            if selectedTab == .apps {
                Button { isShowingNewAppSheet = true } label: {
                    Label("New App", systemImage: "plus")
                }
                .buttonStyle(PrimaryPillButtonStyle())
                .keyboardShortcut("n", modifiers: [.command])
            } else if selectedTab == .editors {
                Button { isShowingNewEditorSheet = true } label: {
                    Label("New Editor", systemImage: "plus")
                }
                .buttonStyle(PrimaryPillButtonStyle())
            } else if selectedTab == .ports {
                Button(action: { portManager.refresh() }) {
                    HStack(spacing: Theme.Space.sm) {
                        if portManager.isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise").accessibilityHidden(true)
                        }
                        Text("Refresh")
                    }
                }
                .buttonStyle(SecondaryPillButtonStyle())
                .disabled(portManager.isRefreshing)
                .accessibilityLabel("Refresh")
            } else if selectedTab == .hosts {
                HostsApplyProgressView(isApplying: hostsStore.isApplying)
            }
        }
        .padding(.bottom, Theme.Space.lg)
    }
}

#if DEBUG
#Preview {
    DesignApplicationPreview()
}
#endif

/// ウィンドウ左端の縦のアイコン列。いちばん上にアプリのアイコン、その下にタブ、いちばん下に開発の応援・設定タブ・ヘルプ。
private struct NavigationRail: View {
    @Binding var selectedTab: MainTab

    @EnvironmentObject private var quickSwitcher: QuickSwitcherController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var style: Theme.Style { .application(for: colorScheme) }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .shadow(color: Theme.accent.opacity(colorScheme == .dark ? 0 : 0.25), radius: 6, y: 2)
                .padding(.top, 14)
                .padding(.bottom, 6)
                .help("AppPlanter")
                .accessibilityLabel("AppPlanter")

            ThemedDivider()
                .frame(width: 32)
                .padding(.bottom, 4)

            ForEach(MainTab.primary, id: \.self) { tab in
                RailButton(title: tab.title, systemImage: tab.systemImage, isSelected: selectedTab == tab) {
                    selectedTab = tab
                }
                // ショートカットの記録中は、入力をタブの切り替えに使わない。
                .keyboardShortcut(quickSwitcher.isRecording ? nil : tab.shortcut.map { KeyboardShortcut($0, modifiers: .command) })
            }

            Spacer()

            RailButton(title: MainTab.settings.title, systemImage: MainTab.settings.systemImage, isSelected: selectedTab == .settings) {
                selectedTab = .settings
            }

            RailButton(title: String(localized: "AppPlanter Help"), systemImage: "questionmark.circle") {
                openWindow(id: "help")
            }

            RailButton(title: MainTab.support.title, systemImage: MainTab.support.systemImage, isSelected: selectedTab == .support) {
                selectedTab = .support
            }
            .padding(.bottom, 14)
        }
        .frame(width: Theme.Metrics.railWidth)
        .frame(maxHeight: .infinity)
        .background(Theme.rail)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(style.border(increasedContrast: contrast == .increased))
                .frame(width: 0.5)
        }
    }
}

/// アイコン列のボタン。選択中はアクセントの面に onAccent のアイコン（コントラストを確保）。
/// ホバーの状態を持つので、ButtonStyle ではなく View にしている。
private struct RailButton: View {
    let title: String
    let systemImage: String
    var isSelected = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isFocused) private var isFocused
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var style: Theme.Style { .application(for: colorScheme) }
    private var radius: CGFloat { style.isMidnightSlate ? Theme.Radius.control : 12 }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(style.isMidnightSlate
                    ? (isSelected && activeState != .inactive ? style.accent : (isHovered ? style.ink : style.mute))
                    : (isSelected ? style.onAccent : (isHovered ? style.ink : style.mute)))
                .frame(width: Theme.Metrics.railButton, height: Theme.Metrics.railButton)
                .background {
                    if isSelected {
                        if style.isMidnightSlate {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill((activeState == .inactive ? style.mute : style.accent).opacity(Theme.Surface.selectionOpacity))
                        } else {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .fill(style.accentGradient)
                                .shadow(color: style.accent.opacity(0.35), radius: 6, y: 2)
                        }
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .fill(style.isMidnightSlate ? style.color(\.elevated) : style.subtleFill)
                    }
                }
                .overlay {
                    if style.isMidnightSlate && (isSelected || isFocused) {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .stroke(isFocused || contrast == .increased ? style.accent : style.accent.opacity(0.4), lineWidth: isFocused || contrast == .increased ? 1.5 : 0.5)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(style.isMidnightSlate ? Theme.Motion.feedback(reduceMotion: reduceMotion) : nil, value: isHovered)
        .help(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
