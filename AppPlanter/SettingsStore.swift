import Foundation
import Combine
import ServiceManagement

final class SettingsStore: ObservableObject {

    // MARK: - Launch at Login

    @Published private(set) var launchAtLogin: Bool = false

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
        launchAtLogin = SMAppService.mainApp.status == .enabled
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

    // MARK: - Init

    init() {
        let ud = UserDefaults.standard
        self.hasAcceptedTerms   = ud.bool(forKey: Keys.hasAcceptedTerms)
        self.showWindowAtLaunch = ud.bool(forKey: Keys.showWindowAtLaunch)
        self.notifyOnCrash      = ud.object(forKey: Keys.notifyOnCrash) as? Bool ?? true
        self.notifyOnStart      = ud.object(forKey: Keys.notifyOnStart) as? Bool ?? true
        self.checkForUpdatesAutomatically = ud.object(forKey: Keys.checkForUpdatesAutomatically) as? Bool ?? true
        self.launchAtLogin      = SMAppService.mainApp.status == .enabled
    }

    // MARK: - Keys

    enum Keys {
        static let hasAcceptedTerms   = "hasAcceptedTerms"
        static let showWindowAtLaunch = "showWindowAtLaunch"
        static let notifyOnCrash      = "notifyOnCrash"
        static let notifyOnStart      = "notifyOnStart"
        static let checkForUpdatesAutomatically = "checkForUpdatesAutomatically"
    }
}
