import Foundation

/// エージェントからの操作（段階 O）を行う。登録済みのアプリを、人がボタンを押すのと同じ範囲で動かす。
///
/// 許可の判定は済んでいる前提で呼ぶ（`AgentService` が `AgentPermissionPolicy` を通す）。ストアには
/// 直接触らず、`Environment` のクロージャを通すので、テストでは差し替えられる。新しい登録、コマンドの
/// 変更、ドメインの追加、AppPlanter が起動していないプロセスの停止は、ここに足さない（docs/AI_AGENTS.md）。
@MainActor
final class AgentOperator {

    /// hosts の書き込みの結果。nil なら成功。
    typealias HostsOutcome = HostsStore.Failure?

    struct Environment {
        var isRunning: (DevApp) -> Bool
        var processID: (DevApp) -> Int?
        /// ログから見つけた URL（固定 URL は含めない）。
        var detectedURL: (DevApp) -> String?
        var lastDetectedPort: (DevApp) -> Int?
        var start: (DevApp) -> Void
        var stop: (DevApp) -> Void
        var lastOutcome: (DevApp) -> ProcessRunOutcome?
        var logFile: (DevApp) -> URL?
        var runStart: (DevApp) -> Date?
        /// 設定の「ログの読み取りを許可」。OFF のときは、ログから取り出した文字を答えに載せない。
        var logAccessEnabled: () -> Bool
        /// 結果に載せるアプリの姿。
        var describe: (DevApp) -> AgentApp
        /// 開くときの URL（ドメインと HTTPS を反映したもの）。
        var openURL: (DevApp) -> String?
        var listeningPorts: () async -> [PortInfo]
        /// プロセスの作業フォルダ。ポートを使っているのがこのアプリの古いコピーかを見分けるのに使う。
        var workingDirectory: (Int) -> String? = { ProcessWorkingDirectory.path(pid: $0) }
        var isListening: (UInt16) async -> Bool
        var editors: () -> [EditorApp]
        var openInEditor: (DevApp, EditorApp, @escaping @MainActor (String) -> Void) -> Void
        var openInTerminal: (DevApp, @escaping (String) -> Void) -> Void
        var openInBrowser: (DevApp, @escaping (String) -> Void) -> Void
        var hostsAvailable: () -> Bool
        var hasDomain: (DevApp) -> Bool
        var profiles: () -> [HostsProfile]
        var setDomain: (UUID, Bool) async -> HostsOutcome
        var setProfile: (UUID, Bool) async -> HostsOutcome
        var pollInterval: Duration = .milliseconds(300)
        var stopTimeout: TimeInterval = 10
    }

    static let crashLogLines = 40

    private let environment: Environment

    init(environment: Environment) {
        self.environment = environment
    }

    // MARK: - 起動・停止

    func start(_ app: DevApp, wait: Bool, timeout: TimeInterval) async throws(AgentError) -> AgentOperationResult {
        let env = environment
        if env.isRunning(app) {
            return AgentOperationResult(app: env.describe(app), ready: nil, url: sharedURL(app),
                                        note: "\(app.name) is already running. AppPlanter did not start another copy.")
        }
        let expected = AgentPortConflict.expectedPort(configuredURL: app.localURL, lastDetectedPort: env.lastDetectedPort(app))
        if expected != nil, let blocker = AgentPortConflict.blocker(port: expected, ports: await env.listeningPorts(), ownProcessGroups: []) {
            var message = AgentPortConflict.describe(blocker)
            if let cwd = env.workingDirectory(blocker.pid),
               case .found = AgentAppMatcher.app(containing: cwd, in: [app]) {
                message += " It runs in \(app.name)'s folder (\(cwd)), so it is probably a copy of this app that was started outside AppPlanter. You can ask the user to stop it with request_stop_process."
            }
            throw AgentError(.portInUse, message)
        }

        env.start(app)
        guard env.isRunning(app), let processID = env.processID(app) else {
            return stoppedResult(app, note: "\(app.name) could not start.")
        }
        guard wait else {
            return AgentOperationResult(app: env.describe(app), ready: nil, url: sharedURL(app),
                                        note: "Started \(app.name). Not waiting until it answers.")
        }

        let clock = ContinuousClock()
        let began = clock.now
        while true {
            guard env.isRunning(app), env.processID(app) == processID else {
                return stoppedResult(app, note: "\(app.name) stopped right after starting.")
            }
            let elapsed = Self.seconds(clock.now - began)
            let ready: Bool
            switch AgentReadiness.check(detectedURL: env.detectedURL(app), configuredURL: app.localURL, elapsed: elapsed) {
            case .ready: ready = true
            case .probe(let port): ready = await env.isListening(port)
            case .notYet: ready = false
            }
            if ready {
                return AgentOperationResult(app: env.describe(app), ready: true, url: sharedURL(app),
                                            note: "\(app.name) is running and answering.")
            }
            if elapsed >= timeout {
                return AgentOperationResult(app: env.describe(app), ready: false, url: sharedURL(app),
                                            note: "\(app.name) is running but did not answer within \(Int(timeout)) seconds. Use read_logs to see its progress.")
            }
            try? await Task.sleep(for: env.pollInterval)
        }
    }

    func stop(_ app: DevApp, wait: Bool) async -> AgentOperationResult {
        let env = environment
        guard env.isRunning(app) else {
            return AgentOperationResult(app: env.describe(app), note: "\(app.name) is not running.")
        }
        env.stop(app)
        guard wait else {
            return AgentOperationResult(app: env.describe(app), note: "Asked \(app.name) to stop.")
        }
        let stopped = await waitUntilStopped(app)
        return AgentOperationResult(app: env.describe(app),
                                    note: stopped ? "\(app.name) has stopped." : "\(app.name) is still stopping.")
    }

    func restart(_ app: DevApp, wait: Bool, timeout: TimeInterval) async throws(AgentError) -> AgentOperationResult {
        if environment.isRunning(app) {
            environment.stop(app)
            guard await waitUntilStopped(app) else {
                throw AgentError(.failed, "\(app.name) did not stop within \(Int(environment.stopTimeout)) seconds, so it was not started again.")
            }
        }
        return try await start(app, wait: wait, timeout: timeout)
    }

    // MARK: - 開く

    func openInEditor(_ app: DevApp, editorName: String?) throws(AgentError) -> AgentOperationResult {
        let editors = environment.editors()
        let editor: EditorApp
        if let editorName {
            guard let match = editors.first(where: { $0.name.compare(editorName, options: .caseInsensitive) == .orderedSame }) else {
                throw AgentError(.failed, "No editor named \(editorName) is registered. Registered editors: \(editors.map(\.name).joined(separator: ", ")).")
            }
            editor = match
        } else {
            guard let first = editors.first else {
                throw AgentError(.failed, "No editors are registered in AppPlanter.")
            }
            editor = first
        }
        var failure: String?
        environment.openInEditor(app, editor) { failure = $0 }
        if let failure { throw AgentError(.failed, failure) }
        return AgentOperationResult(app: environment.describe(app), note: "Asked \(editor.name) to open \(app.workingDirectory).")
    }

    func openInTerminal(_ app: DevApp) throws(AgentError) -> AgentOperationResult {
        var failure: String?
        environment.openInTerminal(app) { failure = $0 }
        if let failure { throw AgentError(.failed, failure) }
        return AgentOperationResult(app: environment.describe(app), note: "Opened \(app.workingDirectory) in the terminal.")
    }

    func openInBrowser(_ app: DevApp) throws(AgentError) -> AgentOperationResult {
        var failure: String?
        environment.openInBrowser(app) { failure = $0 }
        if let failure {
            // 理由の文には URL が入ることがある。ログから見つけた URL のときは、そのまま返さない。
            let quotesLog = !environment.logAccessEnabled() && environment.detectedURL(app) != nil
            throw AgentError(.failed, quotesLog ? "AppPlanter could not open \(app.name)'s URL in the browser." : failure)
        }
        return AgentOperationResult(app: environment.describe(app), url: sharedURL(app),
                                    note: "Opened \(app.name) in the browser.")
    }

    // MARK: - hosts

    func setDomain(_ app: DevApp, enabled: Bool) async throws(AgentError) -> AgentOperationResult {
        guard environment.hasDomain(app) else {
            throw AgentError(.failed, "\(app.name) has no local domain. Only the user can add one, in AppPlanter.")
        }
        try checkHostsAvailable()
        if let failure = await environment.setDomain(app.id, enabled) {
            throw Self.error(for: failure)
        }
        return AgentOperationResult(app: environment.describe(app), url: sharedURL(app),
                                    note: "Turned \(app.name)'s domain \(enabled ? "on" : "off").")
    }

    func setProfile(_ reference: String, enabled: Bool) async throws(AgentError) -> AgentOperationResult {
        let profiles = environment.profiles()
        let profile: HostsProfile
        if let id = UUID(uuidString: reference), let match = profiles.first(where: { $0.id == id }) {
            profile = match
        } else {
            let hits = profiles.filter { $0.name.compare(reference, options: .caseInsensitive) == .orderedSame }
            guard let first = hits.first else {
                throw AgentError(.failed, "No hosts profile is named \(reference). Call get_hosts_state to see them.")
            }
            guard hits.count == 1 else {
                throw AgentError(.ambiguousApp, "Several profiles are named \(reference). Use one of these ids: \(hits.map(\.id.uuidString).joined(separator: ", ")).")
            }
            profile = first
        }
        try checkHostsAvailable()
        if let failure = await environment.setProfile(profile.id, enabled) {
            throw Self.error(for: failure)
        }
        return AgentOperationResult(note: "Turned the hosts profile \(profile.name) \(enabled ? "on" : "off").")
    }

    // MARK: - 内部

    /// 答えに載せる URL。
    private func sharedURL(_ app: DevApp) -> String? {
        AgentURLDisclosure.url(environment.openURL(app), fromLog: environment.detectedURL(app) != nil,
                               logAccessEnabled: environment.logAccessEnabled())
    }

    private func checkHostsAvailable() throws(AgentError) {
        guard environment.hostsAvailable() else {
            throw AgentError(.hostsUnavailable, "AppPlanter cannot change /etc/hosts right now: the hosts helper is not installed or approved, or another change is being written. Ask the user to check the Hosts tab.")
        }
    }

    private func waitUntilStopped(_ app: DevApp) async -> Bool {
        let clock = ContinuousClock()
        let began = clock.now
        while environment.isRunning(app) {
            if Self.seconds(clock.now - began) >= environment.stopTimeout { return false }
            try? await Task.sleep(for: environment.pollInterval)
        }
        return true
    }

    private func stoppedResult(_ app: DevApp, note: String) -> AgentOperationResult {
        var text = note
        switch environment.lastOutcome(app) {
        case .crashed(let code)?: text += " It exited with code \(code)."
        case .failedToStart(let message)?: text += " \(message)"
        default: break
        }
        var tail: String?
        if !environment.logAccessEnabled() {
            text += " Its log is not included because reading logs is off. The user can turn on Allow reading logs in AppPlanter: Settings > AI Agents."
        } else if let file = environment.logFile(app) {
            tail = try? LogTail.read(fileURL: file, runStart: environment.runStart(app), since: nil,
                                     maxLines: Self.crashLogLines).text
        }
        return AgentOperationResult(app: environment.describe(app), ready: false, url: nil, note: text,
                                    logTail: tail?.isEmpty == false ? tail : nil)
    }

    static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }

    static func error(for failure: HostsStore.Failure) -> AgentError {
        switch failure {
        case .notConfirmed:
            return AgentError(.failed, "The user declined to write these lines to /etc/hosts.")
        case .outOfSync:
            return AgentError(.failed, "AppPlanter's section of /etc/hosts no longer matches its settings, so nothing was written. Ask the user to choose Reapply or Turn All Off in the Hosts tab.")
        case .brokenMarkers:
            return AgentError(.failed, "AppPlanter's section markers in /etc/hosts are damaged, so nothing was written. Ask the user to check the Hosts tab.")
        case .conflicts(let conflicts):
            return AgentError(.failed, "Nothing was written: these names would point to different addresses: \(conflicts.map(\.hostname).joined(separator: ", ")).")
        case .invalidEntries(let entries):
            return AgentError(.failed, "Nothing was written: some entries are not valid: \(entries.map { "\($0.entry.address) \($0.entry.hostname)" }.joined(separator: ", ")).")
        case .unreadable(let message):
            return AgentError(.failed, "AppPlanter could not read /etc/hosts: \(message)")
        case .update(let error):
            return AgentError(.failed, "Writing /etc/hosts failed: \(error).")
        }
    }
}
