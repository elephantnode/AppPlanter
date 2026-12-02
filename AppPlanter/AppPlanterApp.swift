import SwiftUI
import AppKit
import Combine

private func showNSAlert(title: String, message: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.alertStyle = .warning
    alert.runModal()
}

/// macOS の保護で作業フォルダを読めなかったとき。設定を開けるようにする。
private func showFolderAccessAlert(for app: DevApp) {
    let alert = NSAlert()
    alert.messageText = String(localized: "macOS blocked access to this folder")
    alert.informativeText = String(format: String(localized: "%1$@ could not read its working directory.\n\n%2$@\n\nAllow AppPlanter in System Settings > Privacy & Security > Files and Folders, then start the app again. If macOS asks to quit AppPlanter, let it reopen."), app.name, app.workingDirectory)
    alert.alertStyle = .warning
    alert.addButton(withTitle: String(localized: "Open System Settings"))
    alert.addButton(withTitle: String(localized: "Cancel"))
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(FolderAccess.settingsURL) }
}

/// 開発用ではない hosts の行を新しく書く前の確認（`HostsWriteReview`）。
///
/// 既定のボタンは「キャンセル」。Return では書かない。
@MainActor
private func confirmHostsEntries(_ entries: [HostsEntry]) -> Bool {
    let alert = NSAlert()
    alert.messageText = String(localized: "Write these lines to /etc/hosts?")
    alert.informativeText = String(localized: "These names will point to these addresses for every account on this Mac. Write them only if you added them yourself.")
        + "\n\n" + HostsWriteReview.displayLines(entries).joined(separator: "\n")
    alert.alertStyle = .warning
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.addButton(withTitle: String(localized: "Write to /etc/hosts"))
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
}

/// URL スキーム（`appplanter://`）の受け口。
///
/// `MenuBarExtra` ベースのアプリでは `.onOpenURL` はウィンドウが無いと発火しないため、
/// シーンの状態に依存しない AppDelegate で受ける。コールド起動でもここは必ず呼ばれる。
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var quickSwitcherSetup: (() -> Void)?
    private var didLaunch = false
    private var didStartQuickSwitcher = false
    private var launchWork: (() -> Void)?
    private var didRunLaunchWork = false

    /// 起動時に 1 回だけ行うこと（利用規約や main ウィンドウを開く、HTTPS の待ち受けを始めるなど）。
    ///
    /// メニューバーの中身の `.task` には置かない。`MenuBarExtra` の中身は、利用者がメニューを初めて
    /// 開くまで現れないので、そこに置くと、ウィンドウが復元されない起動（初回の起動、ログイン時の起動）では
    /// 何も起きなかった。`body` の評価で預かり、起動が終わってから動かす（Quick Switcher と同じ）。
    func configureLaunch(_ work: @escaping () -> Void) {
        guard launchWork == nil else { return }
        launchWork = work
        runLaunchWorkIfReady()
    }
    private func runLaunchWorkIfReady() {
        guard didLaunch, !didRunLaunchWork, let launchWork else { return }
        didRunLaunchWork = true
        Task { @MainActor in launchWork() }
    }

    func configureQuickSwitcher(_ controller: QuickSwitcherController, apps: AppRegistryStore,
                                groups: GroupRegistryStore, editors: EditorRegistryStore, settings: SettingsStore,
                                runtime: QuickSwitcherRuntime) {
        guard quickSwitcherSetup == nil else { return }
        quickSwitcherSetup = { controller.connect(apps: apps, groups: groups, editors: editors, settings: settings, runtime: runtime) }
        startQuickSwitcherIfReady()
    }
    /// 先に起動していた別の AppPlanter。あれば、この起動は何もせずに終了する（`SingleInstancePolicy`）。
    ///
    /// ストアの読み込みや移行より前の `AppPlanterApp.init` から最初に読まれる。テストでは調べない —
    /// テストはアプリを宿にして動くので、開発者の AppPlanter が動いているだけで宿が終了してしまう。
    static let earlierInstance: NSRunningApplication? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              let bundleIdentifier = Bundle.main.bundleIdentifier else { return nil }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .filter { !$0.isTerminated && $0.processIdentifier != ownPID }
        let chosen = SingleInstancePolicy.instanceToDeferTo(
            own: .init(pid: ownPID, startDate: SingleInstancePolicy.startDate(of: ownPID)),
            others: others.map { .init(pid: $0.processIdentifier, startDate: SingleInstancePolicy.startDate(of: $0.processIdentifier)) }
        )
        return others.first { $0.processIdentifier == chosen?.pid }
    }()

    static var isDuplicateLaunch: Bool { earlierInstance != nil }

    /// 先に動いている AppPlanter があることを知らせ、そちらを前面に出してから終了する。
    private func quitInFavorOf(_ other: NSRunningApplication) {
        let alert = NSAlert()
        alert.messageText = String(localized: "AppPlanter is already running")
        alert.informativeText = String(
            format: String(localized: "Another copy of AppPlanter is already running:\n\n%1$@ (version %2$@)\n\nThis copy will quit, so that the two do not overwrite each other's settings and /etc/hosts. To use this copy instead, quit the other one first, then open this one again."),
            other.bundleURL?.path ?? other.localizedName ?? "AppPlanter",
            Self.versionDescription(of: other.bundleURL)
        )
        alert.alertStyle = .informational
        alert.addButton(withTitle: String(localized: "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        other.activate()
        NSApp.terminate(nil)
    }

    private static func versionDescription(of bundleURL: URL?) -> String {
        let info = bundleURL.flatMap { Bundle(url: $0)?.infoDictionary } ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        guard let build = info["CFBundleVersion"] as? String else { return version }
        return "\(version) (\(build))"
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 2 つ目の AppPlanter は、起動時の作業も Quick Switcher も始めずに終了する。
        if let other = Self.earlierInstance {
            quitInFavorOf(other)
            return
        }
        didLaunch = true
        // 前のバージョンが他のユーザーも辿れる権限で作った ~/.appplanter を閉じる。テストでは本物に触れない。
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            Task.detached(priority: .utility) { PrivateFiles.tightenExisting() }
        }
        startQuickSwitcherIfReady()
        runLaunchWorkIfReady()
    }
    private func startQuickSwitcherIfReady() {
        guard didLaunch, !didStartQuickSwitcher, let quickSwitcherSetup else { return }
        didStartQuickSwitcher = true
        Task { @MainActor in quickSwitcherSetup() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // 2 つ目の AppPlanter に届いた URL は、先に動いている方へ渡す。確認シートと利用規約の
        // 判定は、受け取った側（`URLCommandRouter`）がいつもどおり行う。
        if let other = Self.earlierInstance {
            if let bundleURL = other.bundleURL {
                NSWorkspace.shared.open(urls, withApplicationAt: bundleURL, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        }
        MainActor.assumeIsolated {
            URLCommandRouter.shared.handle(urls)
        }
    }
}

@main
struct AppPlanterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @StateObject private var quickSwitcher = QuickSwitcherController()
    @StateObject private var processManager = ProcessManager()
    @StateObject private var appStore = AppRegistryStore()
    @StateObject private var editorStore = EditorRegistryStore()
    @StateObject private var portManager = PortManager()
    @StateObject private var groupStore = GroupRegistryStore()
    @StateObject private var settingsStore = SettingsStore()
    @StateObject private var languageStore = AppLanguageStore()
    @StateObject private var hostsStore = HostsStore()
    @StateObject private var httpsStore = HTTPSStore()
    @StateObject private var hostsHelperManager = HostsHelperManager()
    @StateObject private var navigator = MainWindowNavigator.shared
    @StateObject private var updateChecker = UpdateChecker()
    @StateObject private var urlRouter = URLCommandRouter.shared
    @StateObject private var agentService = AgentService()

    @Environment(\.openWindow) private var openWindow
    @State private var browserLauncher = BrowserLaunchService()

    init() {
        // ストアより先に、生の UserDefaults に対して移行を済ませる。
        //
        // @StateObject.init(wrappedValue:) は @autoclosure @escaping を取るので、
        // 上の AppRegistryStore() などはこの時点では評価されない（SwiftUI が
        // state を設置するときに初めて走る）。したがってここは、どのストアの
        // load() よりも確実に先で、2 つのストアの初期化順も関係なくなる。
        //
        // 先に動いている AppPlanter があれば、この起動はすぐ終了するので、設定には触れない。
        guard !AppDelegate.isDuplicateLaunch else { return }
        AppListMigration.migrateStoredDataIfNeeded(defaults: .standard)
    }

    var body: some Scene {
        // メニューの展開やmainウィンドウの生成に依存せず、アプリ寿命へ接続する。
        let _ = configureQuickSwitcher()
        let _ = configureLaunch()
        MenuBarExtra("AppPlanter", systemImage: "apple.meditate") {
            MenuBarView(
                needsTerms: !settingsStore.hasAcceptedTerms,
                onShowTerms: showTerms,
                runningApps: menuBarRunningApps,
                sections: menuBarSections,
                hiddenItemCount: hiddenMenuBarItemCount,
                editors: editorStore.editors,
                onStart: { id in
                    guard let app = appStore.apps.first(where: { $0.id == id }) else { return }
                    processManager.start(app: app)
                },
                onStop: { id in
                    guard let app = appStore.apps.first(where: { $0.id == id }) else { return }
                    processManager.stop(app: app)
                },
                onOpenURL: { id in
                    guard let app = appStore.apps.first(where: { $0.id == id }) else { return }
                    processManager.openLocalURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id), httpsPort: httpsStore.activePort(for: app.id)) { message in
                        showNSAlert(title: String(localized: "Could not open URL"), message: message)
                    }
                },
                onRevealInFinder: { id in
                    guard let app = appStore.apps.first(where: { $0.id == id }) else { return }
                    processManager.revealInFinder(for: app)
                },
                onOpenInTerminal: { id in
                    guard let app = appStore.apps.first(where: { $0.id == id }) else { return }
                    processManager.openInTerminal(for: app, terminalPath: editorStore.preferredTerminal?.appPath) { message in
                        showNSAlert(title: String(localized: "Could not open Terminal"), message: message)
                    }
                },
                onShowLogs: { id in
                    guard let app = appStore.apps.first(where: { $0.id == id }) else { return }
                    processManager.selectLog(for: app)
                },
                onOpenEditor: { appID, editorID in
                    guard
                        let app = appStore.apps.first(where: { $0.id == appID }),
                        let editor = editorStore.editors.first(where: { $0.id == editorID })
                    else { return }

                    EditorOpener.open(app: app, in: editor) { message in
                        showNSAlert(title: String(localized: "Could not open editor"), message: message)
                    }
                },
                hosts: menuBarHosts,
                onToggleAppDomain: { appID, isOn in
                    Task {
                        let failure = await hostsStore.attempt {
                            HostsConfigurationEditing.settingAppDomain(appID, enabled: isOn, in: $0)
                        }
                        if let failure { showHostsFailure(failure) }
                    }
                },
                onToggleHostsProfile: { profileID, isOn in
                    Task {
                        let failure = await hostsStore.attempt {
                            HostsConfigurationEditing.settingProfile(profileID, enabled: isOn, in: $0)
                        }
                        if let failure { showHostsFailure(failure) }
                    }
                },
                onManageHosts: {
                    navigator.requestedTab = .hosts
                },
                onShowSettings: {
                    navigator.showSettings()
                },
                onShowSupport: {
                    navigator.requestedTab = .support
                },
                onTurnAllHostsOff: {
                    Task {
                        let failure = await hostsStore.attempt(force: true, HostsConfigurationEditing.turningAllOff)
                        if let failure { showHostsFailure(failure) }
                    }
                },
                onRestoreHosts: {
                    Task {
                        let failure = await hostsStore.attempt(HostsConfigurationEditing.restoringLastEnabled)
                        if let failure { showHostsFailure(failure) }
                    }
                },
                availableUpdateVersion: updateChecker.availableUpdate?.version,
                onShowUpdate: {
                    // ダウンロードのボタンは About にある。開くのはリリースのページだけで、入れ替えは手動。
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "about")
                }
            )
            .onChange(of: urlRouter.pendingDraft) {
                routeURLCommandIfNeeded()
            }
            .onChange(of: urlRouter.errorAlert?.id) {
                routeURLCommandIfNeeded()
            }
        }

        Window("AppPlanter", id: "main") {
            MainWindowContent()
                .environmentObject(appStore)
                .environmentObject(processManager)
                .environmentObject(processManager.logs)
                .environmentObject(editorStore)
                .environmentObject(portManager)
                .environmentObject(groupStore)
                .environmentObject(urlRouter)
                .environmentObject(agentService)
                .environmentObject(hostsStore)
                .environmentObject(httpsStore)
                .environmentObject(hostsHelperManager)
                .environmentObject(settingsStore)
                .environmentObject(languageStore)
                .environmentObject(quickSwitcher)
        }
        .defaultSize(width: Theme.Metrics.minimumWindowWidth, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) { }
            AppCommands(
                onQuickSwitcher: { quickSwitcher.invoke(fromShortcut: false) },
                onShowSettings: { showMain { navigator.showSettings() } },
                onShowCommandLine: { showMain { navigator.showSettings(.commandLine) } },
                onShowSupport: { showMain { navigator.requestedTab = .support } }
            )
        }

        Window("Terms of Use", id: "terms") {
            TermsView()
                .environmentObject(settingsStore)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("About AppPlanter", id: "about") {
            AboutView()
                .environmentObject(updateChecker)
        }
        .windowResizability(.contentSize)

        Window("AppPlanter Help", id: "help") {
            HelpView()
        }
        .defaultSize(width: 700, height: 520)
    }

    // MARK: - 起動

    /// 起動時に 1 回だけ行うこと。`AppDelegate.configureLaunch` が、起動が終わってから呼ぶ。
    /// テストのホストとして起動したときは何もしない（本物の設定やウィンドウに触れない）。
    private func configureLaunch() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        appDelegate.configureLaunch { handleLaunch() }
    }

    private func handleLaunch() {
        // 削除済みのアプリを指すドメイン設定を掃除する。登録の読み込みに失敗している
        // ときはアプリ一覧が空に見えるので、全部を孤立と誤認しないよう触らない。
        if appStore.persistenceError == nil {
            hostsStore.removeOrphanAppDomains(keeping: Set(appStore.apps.map(\.id)))
        }
        processManager.onFolderAccessBlocked = { showFolderAccessAlert(for: $0) }
        hostsStore.confirmNewEntries = { confirmHostsEntries($0) }
        httpsStore.follow(hosts: hostsStore, apps: appStore, processes: processManager, settings: settingsStore)
        // AI エージェントのソケット。設定で ON にしていて、利用規約に同意しているときだけ開く。
        // ショートカット・Spotlight・Siri からの起動・停止の窓口（メニューバーで押すのと同じ範囲）。
        AppIntentBridge.shared.connect(AppIntentBridge.Actions(
            apps: { [appStore] in appStore.apps },
            termsAccepted: { [settingsStore] in settingsStore.hasAcceptedTerms },
            isRunning: { [processManager] in processManager.isRunning(app: $0) },
            start: { [processManager] in processManager.start(app: $0) },
            stop: { [processManager] in processManager.stop(app: $0) },
            openWhenReady: { [processManager, hostsStore, httpsStore, browserLauncher] app, onError in
                let open: @MainActor @Sendable () -> Void = {
                    processManager.openLocalURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id),
                                                httpsPort: httpsStore.activePort(for: app.id)) { message in
                        NSApp.activate(ignoringOtherApps: true)
                        showNSAlert(title: String(localized: "Could not open URL"), message: message)
                    }
                }
                guard processManager.resolvedURL(for: app) != nil || processManager.isRunning(app: app) else {
                    return onError(String(localized: "No URL configured."))
                }
                browserLauncher.openWhenReady(
                    appID: app.id,
                    snapshot: {
                        .init(processID: processManager.launchedProcessID(for: app),
                              detectedURL: processManager.detectedURLByAppID[app.id], configuredURL: app.localURL)
                    },
                    open: open,
                    onTimeout: {
                        Task {
                            await AppNotificationService.sendIfAuthorized(
                                title: String(format: String(localized: "%@ was not opened in the browser"), app.name),
                                body: String(localized: "The app is running, but its URL did not respond. Check its logs, or set its Local URL.")
                            )
                        }
                    }
                )
            }
        ))
        agentService.connect(apps: appStore, groups: groupStore, processes: processManager,
                             hosts: hostsStore, https: httpsStore, settings: settingsStore,
                             editors: editorStore, hostsHelper: hostsHelperManager, ports: portManager)
        // 利用規約に同意する前と、設定で切ったときは通信しない（テストでは `configureLaunch` がここまで来させない）。
        updateChecker.startAutomaticChecks { [settingsStore] in
            settingsStore.hasAcceptedTerms && settingsStore.checkForUpdatesAutomatically
        }
        if !settingsStore.hasAcceptedTerms {
            showTerms()
        } else if settingsStore.showWindowAtLaunch {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }
        // コールド起動では URL がシーン構築より先に届く。ここで拾い直す。
        routeURLCommandIfNeeded()
    }

    // MARK: - ウィンドウ

    private func showTerms() {
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "terms")
    }

    /// 規約に同意するまでは、代わりに規約の画面を出す。
    private func showMain(preparing: () -> Void = {}) {
        guard settingsStore.hasAcceptedTerms else { return showTerms() }
        preparing()
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }

    // MARK: - URL スキーム

    private func configureQuickSwitcher() {
        quickSwitcher.onManage = { tab in showMain { navigator.requestedTab = tab } }
        quickSwitcher.onSettings = { showMain { navigator.showSettings() } }
        quickSwitcher.onTerms = showTerms
        appDelegate.configureQuickSwitcher(quickSwitcher, apps: appStore, groups: groupStore,
                                          editors: editorStore, settings: settingsStore, runtime: quickSwitcherRuntime)
    }

    private var quickSwitcherRuntime: QuickSwitcherRuntime {
        QuickSwitcherRuntime(
            actions: { [processManager, hostsStore, httpsStore] app in
                QuickSwitcherAction.available(
                    hasCommand: !app.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    isRunning: processManager.isRunning(app: app),
                    hasURL: processManager.resolvedURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id),
                                                       httpsPort: httpsStore.activePort(for: app.id)) != nil
                )
            },
            perform: { [processManager, hostsStore, httpsStore, browserLauncher] action, app in
                let open: @MainActor @Sendable () -> Void = {
                    processManager.openLocalURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id),
                                                httpsPort: httpsStore.activePort(for: app.id)) { message in
                        NSApp.activate(ignoringOtherApps: true)
                        showNSAlert(title: String(localized: "Could not open URL"), message: message)
                    }
                }
                switch action {
                case .openInBrowser: return open()
                case .stop: return processManager.stop(app: app)
                case .start, .startAndOpen: break
                }

                processManager.start(app: app)
                // メイン画面が無いと起動失敗のアラートが見えないので、ここで出す。
                if !processManager.isRunning(app: app), let alert = processManager.launchAlert {
                    processManager.launchAlert = nil
                    NSApp.activate(ignoringOtherApps: true)
                    showNSAlert(title: alert.title, message: alert.message)
                }
                guard action == .startAndOpen else { return }
                browserLauncher.openWhenReady(
                    appID: app.id,
                    snapshot: {
                        .init(processID: processManager.launchedProcessID(for: app),
                              detectedURL: processManager.detectedURLByAppID[app.id], configuredURL: app.localURL)
                    },
                    open: open,
                    onTimeout: {
                        // 数分後に前面へ割り込まないよう、アラートではなく通知で知らせる。
                        Task {
                            await AppNotificationService.sendIfAuthorized(
                                title: String(format: String(localized: "%@ was not opened in the browser"), app.name),
                                body: String(localized: "The app is running, but its URL did not respond. Check its logs, or set its Local URL.")
                            )
                        }
                    }
                )
            },
            changes: Publishers.Merge(processManager.$statusTextByAppID.map { _ in () },
                                      processManager.$detectedURLByAppID.map { _ in () }).eraseToAnyPublisher()
        )
    }

    /// URL スキームで届いた要求を、それを表示できる場所まで運ぶ。
    ///
    /// 確認シートもエラーアラートも main ウィンドウが宿主なので、
    /// メニューバーだけの状態で URL が来たときはここでウィンドウを開く。
    private func routeURLCommandIfNeeded() {
        guard urlRouter.pendingDraft != nil || urlRouter.errorAlert != nil else { return }

        // 規約に同意するまでは登録させない。URL からゲートを迂回されないよう、
        // 受け取った要求は破棄して規約画面だけを出す。
        guard settingsStore.hasAcceptedTerms else {
            urlRouter.discardPendingDraft()
            urlRouter.errorAlert = nil
            showTerms()
            return
        }

        showMain()
    }

    // MARK: - メニューバー用スナップショット

    /// メニューバーは observable state を持たず、値のスナップショットだけを受け取る。
    private var menuBarSections: [MenuBarSectionData] {
        // 非表示にしたアプリ（アプリ自身か、所属グループで隠したもの）はここで落とす。
        // 分岐が 2 本あるので先に絞っておく。
        let visibleApps = AppListGrouping.menuBarApps(apps: appStore.apps, groups: groupStore.groups)

        // グループを 1 つも作っていないうちは見出しを出さない。title を nil に
        // したまま 1 セクションだけ渡し、MenuBarView を従来の平坦な描画に落とす。
        guard !groupStore.groups.isEmpty else {
            let items = visibleApps.map(menuBarItem)
            return items.isEmpty ? [] : [MenuBarSectionData(id: nil, title: nil, items: items)]
        }

        // 空のグループはメニューバーには出さない（項目数を抑える）。
        // 全員が非表示になったグループも、この指定によって見出しごと消える。
        return AppListGrouping.sections(
            apps: visibleApps,
            groups: groupStore.groups,
            includingEmptyGroups: false
        ).map { section in
            MenuBarSectionData(
                id: section.id,
                title: section.name ?? String(localized: "Ungrouped"),
                items: section.apps.map(menuBarItem)
            )
        }
    }

    /// メニューバー上部の「起動中」表示用スナップショット。
    /// 起動中であることはメニューバーからの表示可否とは無関係なので、
    /// showsInMenuBar では絞らず、起動中のアプリはすべて出す。
    private var menuBarRunningApps: [MenuBarRunningAppData] {
        appStore.apps
            .filter { processManager.isRunning(app: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { app in
                MenuBarRunningAppData(
                    id: app.id,
                    name: app.name,
                    localURL: processManager.resolvedURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id), httpsPort: httpsStore.activePort(for: app.id))
                )
            }
    }

    /// 登録はされているがメニューバーから隠しているアプリの数。
    /// 空状態の文言を「未登録」と「全部隠した」で出し分けるために渡す。
    private var hiddenMenuBarItemCount: Int {
        appStore.apps.count - AppListGrouping.menuBarApps(apps: appStore.apps, groups: groupStore.groups).count
    }

    /// Hosts メニューのスナップショット。ドメインを設定したアプリと、プロファイルのあるグループだけを出す。
    private var menuBarHosts: MenuBarHostsData {
        let configuration = hostsStore.configuration
        let appDomains = appStore.apps.compactMap { app -> MenuBarHostsData.Item? in
            guard let binding = configuration.appDomain(for: app.id), !binding.hostnames.isEmpty else { return nil }
            return MenuBarHostsData.Item(
                id: app.id,
                title: String(format: String(localized: "%1$@ — %2$@"), app.name, binding.hostnames.joined(separator: ", ")),
                isOn: binding.isEnabled
            )
        }
        let groups = configuration.groups.compactMap { group -> MenuBarHostsData.Group? in
            let profiles = configuration.profiles(in: group.id)
            guard !profiles.isEmpty else { return nil }
            return MenuBarHostsData.Group(
                id: group.id,
                name: group.name,
                isExclusive: group.effectiveMode == .exclusive,
                profiles: profiles.map { MenuBarHostsData.Item(id: $0.id, title: $0.name, isOn: $0.isEnabled) }
            )
        }

        let notice: String?
        if hostsHelperManager.status != .enabled {
            notice = String(localized: "Install the hosts helper in the Hosts tab to switch entries.")
        } else if hostsStore.fileStatus != .inSync {
            notice = String(localized: "/etc/hosts needs attention. Open the Hosts tab.")
        } else {
            notice = nil
        }

        return MenuBarHostsData(
            appDomains: appDomains,
            groups: groups,
            canToggle: hostsHelperManager.status == .enabled && !hostsStore.isApplying,
            notice: notice,
            isAllOff: configuration.isAllOff,
            canRestore: configuration.canRestoreLastEnabled
        )
    }

    /// メニューバーからの切り替えが失敗したとき。メイン画面が無いこともあるのでアラートで出す。
    private func showHostsFailure(_ failure: HostsStore.Failure) {
        // 確認で取りやめたのは利用者自身。
        guard failure != .notConfirmed else { return }
        let message = failure.message { $0.displayName(apps: appStore.apps, configuration: hostsStore.configuration) }
        NSApp.activate(ignoringOtherApps: true)
        showNSAlert(title: String(localized: "Could not update /etc/hosts"), message: message)
    }

    private func menuBarItem(_ app: DevApp) -> MenuBarItemData {
        MenuBarItemData(
            id: app.id,
            name: app.name,
            workingDirectory: app.workingDirectory,
            localURL: processManager.resolvedURL(for: app, preferredHost: hostsStore.activeHostname(for: app.id), httpsPort: httpsStore.activePort(for: app.id)),
            isRunning: processManager.isRunning(app: app),
            hasCommand: !app.shellCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }
}

// MARK: - Commands

struct AppCommands: Commands {
    var onQuickSwitcher: () -> Void = {}
    let onShowSettings: () -> Void
    var onShowCommandLine: () -> Void = {}
    var onShowSupport: () -> Void = {}
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Quick Switcher…", action: onQuickSwitcher)
        }
        CommandGroup(replacing: .appInfo) {
            Button("About AppPlanter") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "about")
            }
            Button("Check for Updates…") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "about")
            }
            supportButton
        }

        // 設定はメイン画面のタブなので、標準の設定ウィンドウの代わりにそのタブを開く。
        CommandGroup(replacing: .appSettings) {
            Button("Settings…", action: onShowSettings)
            .keyboardShortcut(",", modifiers: .command)
            // 直接コピーせず設定の区分を開く。PATH に無い場所への設置や更新の判断はそこで見せる。
            Button("Install Command Line Tool…", action: onShowCommandLine)
        }

        CommandGroup(replacing: .help) {
            Button("AppPlanter Help") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "help")
            }
            .keyboardShortcut("?", modifiers: .command)
            supportButton
        }
    }

    /// メイン画面の「開発を応援」を開く。ブラウザは、その画面のボタンを押したときだけ開く。
    private var supportButton: some View {
        Button("Support Development…", action: onShowSupport)
    }
}
