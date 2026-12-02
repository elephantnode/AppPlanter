import Foundation
import Combine
import AppKit

/// AI エージェントの窓口。設定 > AI エージェントのスイッチに合わせてソケットを開け閉めし、
/// 届いた要求に、ストアから写し取った値で答える。
///
/// 第 1 段階は読み取りだけで、ストアを変える操作は持たない（docs/AI_AGENTS.md）。
/// 開くのは `AppPlanterApp.handleLaunch` からなので、テストの宿と、後から起動した 2 つ目の
/// AppPlanter では開かない。
@MainActor
final class AgentService: ObservableObject {

    struct ActivityEntry: Identifiable, Equatable {
        let id = UUID()
        let date: Date
        let client: String
        let method: String
        /// 許可して答えたときは nil。断ったときはその理由。
        let failure: AgentError.Code?
    }

    static let activityLimit = 100

    @Published private(set) var isListening = false
    @Published private(set) var listenFailure: String?
    /// 最近の要求。メモリにだけ持ち、ディスクには書かない。
    @Published private(set) var activity: [ActivityEntry] = []

    /// 写し取り元のストア。`connect` で受け取る。
    private struct Sources {
        let apps: AppRegistryStore
        let groups: GroupRegistryStore
        let processes: ProcessManager
        let hosts: HostsStore
        let https: HTTPSStore
        let settings: SettingsStore
        let editors: EditorRegistryStore
        let hostsHelper: HostsHelperManager
    }

    private var sources: Sources?
    /// 操作を断ったクライアント名。AppPlanter を終了するまで、確認を出し直さない。ディスクには書かない。
    private var deniedClients: Set<String> = []
    /// いま確認を出しているクライアント名。確認は同時に 1 つまで。
    private var pendingApproval: String?
    private var server: AgentControlServer?
    private var cancellables: Set<AnyCancellable> = []

    /// ストアをつなぎ、スイッチと利用規約の同意に合わせてソケットを開け閉めし始める。
    func connect(apps: AppRegistryStore, groups: GroupRegistryStore, processes: ProcessManager,
                 hosts: HostsStore, https: HTTPSStore, settings: SettingsStore,
                 editors: EditorRegistryStore, hostsHelper: HostsHelperManager) {
        guard sources == nil else { return }
        sources = Sources(apps: apps, groups: groups, processes: processes, hosts: hosts, https: https,
                          settings: settings, editors: editors, hostsHelper: hostsHelper)
        settings.$agentAccessEnabled
            .combineLatest(settings.$hasAcceptedTerms)
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] shouldListen in self?.setListening(shouldListen) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.shutDown() }
            .store(in: &cancellables)
    }

    /// 終了するときにソケットのファイルを片付ける。
    func shutDown() {
        setListening(false)
    }

    // MARK: - ソケット

    private func setListening(_ shouldListen: Bool) {
        if !shouldListen {
            server?.stop()
            server = nil
            isListening = false
            return
        }
        guard server == nil else { return }
        do {
            try PrivateFiles.prepareDirectory(AgentConstants.directory)
            server = try AgentControlServer(socketURL: AgentConstants.socketURL) { [weak self] request in
                await self?.respond(to: request)
                    ?? .failure(id: request.id, AgentError(.internal, "AppPlanter is quitting."))
            }
            isListening = true
            listenFailure = nil
        } catch {
            isListening = false
            listenFailure = String(describing: error)
        }
    }

    // MARK: - 要求への答え

    private func respond(to request: AgentRequest) async -> AgentResponse {
        if let method = AgentMethod(rawValue: request.method), method.tier == .operate {
            let response = await operate(method, request: request)
            record(request, failure: response.error?.code)
            return response
        }
        guard let snapshot = makeSnapshot() else {
            return .failure(id: request.id, AgentError(.internal, "AppPlanter is not ready."))
        }
        // ログの読み取りと lsof はファイルやプロセスを待つので、main actor の外で行う。
        let response = await Task.detached(priority: .userInitiated) {
            AgentRequestHandler.handle(request, snapshot: snapshot)
        }.value
        record(request, failure: response.error?.code)
        return response
    }

    // MARK: - 操作（段階 O）

    /// 操作の要求。許可を確かめてから、main actor の上で `AgentOperator` に渡す。
    private func operate(_ method: AgentMethod, request: AgentRequest) async -> AgentResponse {
        guard let sources else { return .failure(id: request.id, AgentError(.internal, "AppPlanter is not ready.")) }
        let settings = sources.settings
        let clientName = Self.clientName(request.client)
        let target = request.params["app"]?.stringValue.map { AgentAppMatcher.app(named: $0, in: sources.apps.apps) }
        var excluded = false
        if case .found(let app)? = target { excluded = settings.agentExcludedAppIDs.contains(app.id.uuidString) }

        if let denied = AgentPermissionPolicy.check(
            method: method,
            accessEnabled: settings.agentAccessEnabled,
            logAccessEnabled: settings.agentLogAccessEnabled,
            termsAccepted: settings.hasAcceptedTerms,
            operateEnabled: settings.agentOperateEnabled,
            appExcluded: excluded,
            clientApproval: approval(for: clientName)
        ) {
            // 答えを返してから確認を出す（確認を待つと、エージェントの呼び出しが時間切れになるため）。
            if denied.code == .approvalRequired { askForApproval(clientName) }
            return .failure(id: request.id, denied)
        }

        let params = request.params
        do {
            let result: AgentOperationResult
            let operator_ = AgentOperator(environment: makeOperatorEnvironment(sources))
            if method == .setHostsProfileEnabled {
                guard let profile = params["profile"]?.stringValue, let enabled = params["enabled"]?.boolValue else {
                    throw AgentError(.badRequest, "set_hosts_profile_enabled needs profile and enabled.")
                }
                result = try await operator_.setProfile(profile, enabled: enabled)
            } else {
                let app = try Self.resolve(target, reference: params["app"]?.stringValue)
                let wait = params["wait"]?.boolValue ?? true
                let timeout = AgentReadiness.timeout(params["timeout"]?.intValue)
                switch method {
                case .startApp: result = try await operator_.start(app, wait: wait, timeout: timeout)
                case .stopApp: result = await operator_.stop(app, wait: wait)
                case .restartApp: result = try await operator_.restart(app, wait: wait, timeout: timeout)
                case .openInEditor: result = try operator_.openInEditor(app, editorName: params["editor"]?.stringValue)
                case .openInTerminal: result = try operator_.openInTerminal(app)
                case .openInBrowser: result = try operator_.openInBrowser(app)
                case .setDomainEnabled:
                    guard let enabled = params["enabled"]?.boolValue else {
                        throw AgentError(.badRequest, "set_domain_enabled needs enabled.")
                    }
                    result = try await operator_.setDomain(app, enabled: enabled)
                default:
                    throw AgentError(.unknownMethod, "Unknown method: \(method.rawValue)")
                }
            }
            return .success(id: request.id, try JSONValue.encoding(result))
        } catch let error as AgentError {
            return .failure(id: request.id, error)
        } catch {
            return .failure(id: request.id, AgentError(.internal, error.localizedDescription))
        }
    }

    private static func clientName(_ client: AgentClientInfo?) -> String {
        let name = client?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? AgentConstants.toolExecutableName : String(name.prefix(80))
    }

    private static func resolve(_ match: AgentAppMatcher.Match?, reference: String?) throws(AgentError) -> DevApp {
        switch match {
        case .found(let app)?:
            return app
        case .ambiguous(let apps)?:
            throw AgentError(.ambiguousApp, "Several apps are named \(reference ?? ""). Use one of these ids: \(apps.map(\.id.uuidString).joined(separator: ", ")).")
        case .none?:
            throw AgentError(.unknownApp, "No registered app is named \(reference ?? ""). Call list_apps to see the names.")
        case nil:
            throw AgentError(.badRequest, "Missing argument: app")
        }
    }

    private func approval(for clientName: String) -> AgentPermissionPolicy.ClientApproval {
        guard let settings = sources?.settings else { return .unknown }
        if settings.agentApprovedClients.contains(clientName) { return .approved }
        if deniedClients.contains(clientName) { return .denied }
        return .unknown
    }

    /// 利用者に、このクライアントに操作を許すかを聞く。既定のボタンは「許可しない」。
    private func askForApproval(_ clientName: String) {
        guard pendingApproval == nil else { return }
        pendingApproval = clientName
        Task { @MainActor [weak self] in
            await Task.yield()
            let allowed = confirmAgentClient(clientName)
            guard let self else { return }
            self.pendingApproval = nil
            if allowed {
                if self.sources?.settings.agentApprovedClients.contains(clientName) == false {
                    self.sources?.settings.agentApprovedClients.append(clientName)
                }
            } else {
                self.deniedClients.insert(clientName)
            }
        }
    }

    private func makeOperatorEnvironment(_ sources: Sources) -> AgentOperator.Environment {
        let processes = sources.processes
        let hosts = sources.hosts
        let https = sources.https
        return AgentOperator.Environment(
            isRunning: { processes.isRunning(app: $0) },
            processID: { processes.launchedProcessID(for: $0) },
            detectedURL: { processes.detectedURLByAppID[$0.id] },
            lastDetectedPort: { processes.lastDetectedPortByAppID[$0.id] },
            start: { processes.start(app: $0) },
            stop: { processes.stop(app: $0) },
            lastOutcome: { processes.lastOutcomeByAppID[$0.id] },
            logFile: { processes.expectedLogFileURL(for: $0) },
            runStart: { processes.runStartDate(for: $0) },
            describe: { [weak self] app in
                guard let entry = self?.makeSnapshot()?.apps.first(where: { $0.app.id == app.id }) else {
                    return AgentApp(id: app.id.uuidString, name: app.name, workingDirectory: app.workingDirectory,
                                    status: AgentAppStatus(kind: .stopped), domains: [], usesHTTPS: false, logFile: "")
                }
                return AgentRequestHandler.agentApp(entry, includeCommand: false)
            },
            openURL: { processes.resolvedURL(for: $0, preferredHost: hosts.activeHostname(for: $0.id), httpsPort: https.activePort(for: $0.id)) },
            listeningPorts: { await Task.detached { PortManager.fetchListeningPorts() }.value },
            isListening: { await LocalPortProbe.isListening(port: $0) },
            editors: { sources.editors.editors },
            openInEditor: { app, editor, onError in EditorOpener.open(app: app, in: editor, onError: onError) },
            openInTerminal: { app, onError in
                processes.openInTerminal(for: app, terminalPath: sources.editors.preferredTerminal?.appPath, onError: onError)
            },
            openInBrowser: { app, onError in
                processes.openLocalURL(for: app, preferredHost: hosts.activeHostname(for: app.id),
                                       httpsPort: https.activePort(for: app.id), onError: onError)
            },
            hostsAvailable: { sources.hostsHelper.status == .enabled && !hosts.isApplying },
            hasDomain: { hosts.configuration.appDomain(for: $0.id)?.hostnames.isEmpty == false },
            profiles: { hosts.configuration.profiles },
            setDomain: { id, enabled in
                await hosts.attempt { HostsConfigurationEditing.settingAppDomain(id, enabled: enabled, in: $0) }
            },
            setProfile: { id, enabled in
                await hosts.attempt { HostsConfigurationEditing.settingProfile(id, enabled: enabled, in: $0) }
            }
        )
    }

    private func record(_ request: AgentRequest, failure: AgentError.Code?) {
        let entry = ActivityEntry(date: Date(), client: Self.clientName(request.client),
                                  method: request.method, failure: failure)
        activity.insert(entry, at: 0)
        if activity.count > Self.activityLimit { activity.removeLast(activity.count - Self.activityLimit) }
    }

    private func makeSnapshot() -> AgentSnapshot? {
        guard let sources else { return nil }
        let groupNames = Dictionary(sources.groups.groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let processes = sources.processes
        let apps = sources.apps.apps.map { app -> AgentSnapshot.App in
            let binding = sources.hosts.configuration.appDomain(for: app.id)
            let enabled = binding?.isEnabled == true
            return AgentSnapshot.App(
                app: app,
                groupName: app.groupID.flatMap { groupNames[$0] },
                isRunning: processes.isRunning(app: app),
                pid: processes.launchedProcessID(for: app),
                lastOutcome: processes.lastOutcomeByAppID[app.id],
                url: processes.resolvedURL(
                    for: app,
                    preferredHost: sources.hosts.activeHostname(for: app.id),
                    httpsPort: sources.https.activePort(for: app.id)
                ),
                detectedURL: processes.resolvedURL(for: app),
                domains: enabled ? (binding?.hostnames ?? []) : [],
                usesHTTPS: enabled && binding?.usesHTTPS == true,
                logFile: processes.expectedLogFileURL(for: app),
                runStart: processes.runStartDate(for: app)
            )
        }
        return AgentSnapshot(
            apps: apps,
            hosts: sources.hosts.configuration,
            hostsFileStatus: sources.hosts.fileStatus,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            accessEnabled: sources.settings.agentAccessEnabled,
            logAccessEnabled: sources.settings.agentLogAccessEnabled,
            termsAccepted: sources.settings.hasAcceptedTerms,
            operateEnabled: sources.settings.agentOperateEnabled
        )
    }
}

/// エージェントに操作を許すかの確認。既定のボタンは「許可しない」で、Return では許可しない。
@MainActor
private func confirmAgentClient(_ name: String) -> Bool {
    let alert = NSAlert()
    alert.messageText = String(format: String(localized: "Allow “%@” to operate your apps?"), name)
    alert.informativeText = String(localized: "This AI agent asks to start, stop, and open the apps registered in AppPlanter, and to turn their existing local domains and hosts profiles on or off. It cannot register apps, change commands, or run any other command. The name is reported by the agent itself. You can remove it later in Settings > AI Agents.")
    alert.alertStyle = .warning
    alert.addButton(withTitle: String(localized: "Don't Allow"))
    alert.addButton(withTitle: String(localized: "Allow"))
    NSApp.activate(ignoringOtherApps: true)
    return alert.runModal() == .alertSecondButtonReturn
}
