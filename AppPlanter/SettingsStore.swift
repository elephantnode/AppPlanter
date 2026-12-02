import Foundation
import Combine
import ServiceManagement

final class SettingsStore: ObservableObject {

    // MARK: - Launch at Login

    @Published private(set) var launchAtLoginState: LoginItemState = .off

    /// 登録済みか（承認待ちを含む）。バックアップと「すべての変更を元に戻す」もこれを見る。
    var launchAtLogin: Bool { launchAtLoginState.isRegistered }

    /// システム設定で許可されると状態が変わるので、アプリに戻ってきたときなどに読み直す。
    func refreshLaunchAtLogin() {
        launchAtLoginState = LoginItemState(SMAppService.mainApp.status)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            print("[AppPlanter] Launch at Login error: \(error.localizedDescription)")
        }
        refreshLaunchAtLogin()
    }

    // MARK: - Terms of Service

    @Published var hasAcceptedTerms: Bool {
        didSet { UserDefaults.standard.set(hasAcceptedTerms, forKey: Keys.hasAcceptedTerms) }
    }

    // MARK: - General

    @Published var showWindowAtLaunch: Bool {
        didSet { UserDefaults.standard.set(showWindowAtLaunch, forKey: Keys.showWindowAtLaunch) }
    }

    /// 1 日 1 回まで、GitHub に最新リリースを確認する（`UpdateChecker`）。入れ替えは手動。
    @Published var checkForUpdatesAutomatically: Bool {
        didSet { UserDefaults.standard.set(checkForUpdatesAutomatically, forKey: Keys.checkForUpdatesAutomatically) }
    }

    // MARK: - Notifications

    @Published var notifyOnCrash: Bool {
        didSet { UserDefaults.standard.set(notifyOnCrash, forKey: Keys.notifyOnCrash) }
    }

    @Published var notifyOnStart: Bool {
        didSet { UserDefaults.standard.set(notifyOnStart, forKey: Keys.notifyOnStart) }
    }

    // MARK: - AI Agents

    /// AI エージェント（同梱の appplanter-agent）がソケットにつなぐのを許すか。既定は OFF。
    ///
    /// 許可は Mac の利用者本人の判断なので、`hasAcceptedTerms` と同じく `SettingsArchive` には入れない。
    /// 取り込んだバックアップで、黙ってエージェントに許可が付かないようにするため。
    @Published var agentAccessEnabled: Bool {
        didSet { UserDefaults.standard.set(agentAccessEnabled, forKey: Keys.agentAccessEnabled) }
    }

    /// エージェントにログを読ませるか。ログにはトークンなどが出ることがあり、それがエージェントの
    /// 提供元に送られるので、アクセスとは別に許可してもらう。既定は OFF。バックアップには入れない。
    @Published var agentLogAccessEnabled: Bool {
        didSet { UserDefaults.standard.set(agentLogAccessEnabled, forKey: Keys.agentLogAccessEnabled) }
    }

    /// エージェントに、登録済みのアプリの起動・停止などの操作を許すか。既定は OFF。バックアップには入れない。
    @Published var agentOperateEnabled: Bool {
        didSet { UserDefaults.standard.set(agentOperateEnabled, forKey: Keys.agentOperateEnabled) }
    }

    /// 操作を許したクライアント名（MCP の clientInfo の名前）。名前は自己申告なので、うっかりを防ぐ段差。
    /// バックアップには入れない。
    @Published var agentApprovedClients: [String] {
        didSet { UserDefaults.standard.set(agentApprovedClients, forKey: Keys.agentApprovedClients) }
    }

    /// エージェントに操作させないアプリの id（UUID の文字列）。読み取りはできる。バックアップには入れない。
    @Published var agentExcludedAppIDs: [String] {
        didSet { UserDefaults.standard.set(agentExcludedAppIDs, forKey: Keys.agentExcludedAppIDs) }
    }

    /// エージェントからの依頼（登録、ドメインの追加、プロセスの停止）を受け付けるか。依頼は毎回利用者が
    /// 確かめる。既定は OFF。バックアップには入れない。
    @Published var agentRequestsEnabled: Bool {
        didSet { UserDefaults.standard.set(agentRequestsEnabled, forKey: Keys.agentRequestsEnabled) }
    }

    /// エージェントの MCP の接続が切れたら、そのエージェントが起動したアプリを止めるか。既定は OFF。
    /// バックアップには入れない。
    @Published var agentStopOnDisconnect: Bool {
        didSet { UserDefaults.standard.set(agentStopOnDisconnect, forKey: Keys.agentStopOnDisconnect) }
    }

    // MARK: - Init

    init() {
        let ud = UserDefaults.standard
        self.hasAcceptedTerms   = ud.bool(forKey: Keys.hasAcceptedTerms)
        self.showWindowAtLaunch = ud.bool(forKey: Keys.showWindowAtLaunch)
        self.notifyOnCrash      = ud.object(forKey: Keys.notifyOnCrash) as? Bool ?? true
        self.notifyOnStart      = ud.object(forKey: Keys.notifyOnStart) as? Bool ?? true
        self.checkForUpdatesAutomatically = ud.object(forKey: Keys.checkForUpdatesAutomatically) as? Bool ?? true
        self.agentAccessEnabled = ud.bool(forKey: Keys.agentAccessEnabled)
        self.agentLogAccessEnabled = ud.bool(forKey: Keys.agentLogAccessEnabled)
        self.agentOperateEnabled = ud.bool(forKey: Keys.agentOperateEnabled)
        self.agentApprovedClients = ud.stringArray(forKey: Keys.agentApprovedClients) ?? []
        self.agentExcludedAppIDs = ud.stringArray(forKey: Keys.agentExcludedAppIDs) ?? []
        self.agentRequestsEnabled = ud.bool(forKey: Keys.agentRequestsEnabled)
        self.agentStopOnDisconnect = ud.bool(forKey: Keys.agentStopOnDisconnect)
        self.launchAtLoginState = LoginItemState(SMAppService.mainApp.status)
    }

    // MARK: - Keys

    enum Keys {
        static let hasAcceptedTerms   = "hasAcceptedTerms"
        static let showWindowAtLaunch = "showWindowAtLaunch"
        static let notifyOnCrash      = "notifyOnCrash"
        static let notifyOnStart      = "notifyOnStart"
        static let checkForUpdatesAutomatically = "checkForUpdatesAutomatically"
        static let agentAccessEnabled = "agentAccessEnabled"
        static let agentLogAccessEnabled = "agentLogAccessEnabled"
        static let agentOperateEnabled = "agentOperateEnabled"
        static let agentApprovedClients = "agentApprovedClients"
        static let agentExcludedAppIDs = "agentExcludedAppIDs"
        static let agentRequestsEnabled = "agentRequestsEnabled"
        static let agentStopOnDisconnect = "agentStopOnDisconnect"
    }
}
