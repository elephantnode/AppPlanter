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
    /// エージェントが起動したアプリ。Apps タブの印と、切断時の停止に使う。
    @Published private(set) var launches = AgentLaunchLedger()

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
        let ports: PortManager
    }

    /// エージェントからの依頼。メモリにだけ持つ。
    /// 依頼が開かれたときと、利用者が答えたときに、統合ログへ残す（`AgentAuditLog`）。
    private var requestBook = AgentRequestBook() {
        didSet { AgentAuditLog.requests(from: oldValue.requests, to: requestBook.requests, clients: requestBook.clients) }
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
                 editors: EditorRegistryStore, hostsHelper: HostsHelperManager, ports: PortManager) {
        guard sources == nil else { return }
        sources = Sources(apps: apps, groups: groups, processes: processes, hosts: hosts, https: https,
                          settings: settings, editors: editors, hostsHelper: hostsHelper, ports: ports)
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
            server = try AgentControlServer(
                socketURL: AgentConstants.socketURL,
                onDisconnect: { [weak self] connection in
                    // 弱い参照の変数をそのまま別のタスクへ渡さず、いったん定数にしてから渡す。
                    guard let service = self else { return }
                    Task { @MainActor in service.connectionClosed(connection) }
                }
            ) { [weak self] request, connection in
                await self?.respond(to: request, connection: connection)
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

    private func respond(to request: AgentRequest, connection: UUID) async -> AgentResponse {
        if let method = AgentMethod(rawValue: request.method), method.tier == .operate {
            let response = await operate(method, request: request, connection: connection)
            record(request, failure: response.error?.code)
            return response
        }
        if let method = AgentMethod(rawValue: request.method), method.needsRequestsSwitch {
            let response = await handleRequest(method, request: request)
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
    private func operate(_ method: AgentMethod, request: AgentRequest, connection: UUID) async -> AgentResponse {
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
                let timeout = AgentReadiness.timeout(try AgentRequestHandler.integer("timeout", in: params))
                switch method {
                case .startApp:
                    let wasRunning = sources.processes.isRunning(app: app)
                    result = try await operator_.start(app, wait: wait, timeout: timeout)
                    if !wasRunning { recordLaunch(of: app, by: request.client, connection: connection, sources: sources) }
                case .stopApp: result = await operator_.stop(app, wait: wait)
                case .restartApp:
                    result = try await operator_.restart(app, wait: wait, timeout: timeout)
                    recordLaunch(of: app, by: request.client, connection: connection, sources: sources)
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

    // MARK: - 依頼（段階 C）

    /// 依頼を受け、すぐに pending を返す。利用者への確認は、答えを返した後に出す。
    private func handleRequest(_ method: AgentMethod, request: AgentRequest) async -> AgentResponse {
        guard let sources else { return .failure(id: request.id, AgentError(.internal, "AppPlanter is not ready.")) }
        let settings = sources.settings
        let clientName = Self.clientName(request.client)
        let params = request.params
        let target = params["app"]?.stringValue.map { AgentAppMatcher.app(named: $0, in: sources.apps.apps) }
        var excluded = false
        if case .found(let app)? = target { excluded = settings.agentExcludedAppIDs.contains(app.id.uuidString) }

        if let denied = AgentPermissionPolicy.check(
            method: method,
            accessEnabled: settings.agentAccessEnabled,
            logAccessEnabled: settings.agentLogAccessEnabled,
            termsAccepted: settings.hasAcceptedTerms,
            appExcluded: excluded,
            requestsEnabled: settings.agentRequestsEnabled,
            clientIgnored: requestBook.ignoredClients.contains(clientName)
        ) {
            return .failure(id: request.id, denied)
        }

        do {
            let status: AgentRequestStatus
            switch method {
            case .getRequest:
                guard let id = params["id"]?.stringValue, let found = requestBook.status(of: id) else {
                    throw AgentError(.badRequest, "No request with this id. Requests are kept only while AppPlanter is running.")
                }
                status = found
            case .requestRegisterApp:
                status = try openRegistration(params, clientName: clientName)
            case .requestRegisterWorktree:
                status = try await openWorktreeRegistration(params, clientName: clientName, sources: sources)
            case .requestDomain:
                status = try openDomainRequest(try Self.resolve(target, reference: params["app"]?.stringValue),
                                               hostname: params["hostname"]?.stringValue ?? "",
                                               clientName: clientName, sources: sources)
            case .requestStopProcess:
                guard let port = try AgentRequestHandler.integer("port", in: params) else { throw AgentError(.badRequest, "Missing argument: port") }
                status = try await openStopRequest(port: port, clientName: clientName, sources: sources)
            default:
                throw AgentError(.unknownMethod, "Unknown method: \(method.rawValue)")
            }
            return .success(id: request.id, try JSONValue.encoding(status))
        } catch let error as AgentError {
            return .failure(id: request.id, error)
        } catch {
            return .failure(id: request.id, AgentError(.internal, error.localizedDescription))
        }
    }

    /// 登録の依頼。URL スキームと同じ「Review App Request」のシートに出し、追加を押すのは利用者。
    private func openRegistration(_ params: [String: JSONValue], clientName: String) throws(AgentError) -> AgentRequestStatus {
        guard let dir = params["dir"]?.stringValue else { throw AgentError(.badRequest, "Missing argument: dir") }
        let draft = try AgentRegistrationDraft.make(
            dir: dir, name: params["name"]?.stringValue, command: params["cmd"]?.stringValue,
            url: params["url"]?.stringValue, group: params["group"]?.stringValue, requester: clientName
        )
        return try submit(draft, clientName: clientName)
    }

    /// worktree の派生アプリの登録の依頼。元のアプリから下書きを作り、同じシートに出す。
    private func openWorktreeRegistration(_ params: [String: JSONValue], clientName: String, sources: Sources) async throws(AgentError) -> AgentRequestStatus {
        guard let path = params["path"]?.stringValue else { throw AgentError(.badRequest, "Missing argument: path") }
        guard let info = GitWorktree.inspect(path: path) else {
            throw AgentError(.badRequest, "\(path) is not inside a git worktree. Use request_register_app for other folders.")
        }
        guard case .found(let original) = AgentAppMatcher.app(containing: info.mainDirectory, in: sources.apps.apps) else {
            throw AgentError(.unknownApp, "The repository this worktree belongs to (\(info.mainDirectory)) is not a registered app. Use request_register_app instead.")
        }
        if case .found = AgentAppMatcher.app(containing: info.worktreeDirectory, in: sources.apps.apps) {
            throw AgentError(.badRequest, "This worktree is already registered.")
        }
        let groupName = original.groupID.flatMap { id in sources.groups.groups.first { $0.id == id }?.name }
        let port = try AgentRequestHandler.integer("port", in: params)
        let draft = try AgentWorktreeDraft.make(original: original, info: info, groupName: groupName, port: port,
                                                requester: clientName)
        var status = try submit(draft, clientName: clientName)
        if port == nil {
            let base = sources.processes.lastDetectedPortByAppID[original.id]
                ?? PortOwnerMatcher.port(fromURLString: original.localURL)
            let ports = await Task.detached { PortManager.fetchListeningPorts() }.value
            if let free = AgentPortConflict.freePort(after: base, ports: ports) {
                status.note = (status.note ?? "") + " If both copies use the same port, ask again with port \(free), which looks free."
            }
        }
        return status
    }

    /// 下書きを確認シートに出し、依頼として記録する。
    private func submit(_ draft: DevAppDraft, clientName: String) throws(AgentError) -> AgentRequestStatus {
        let router = URLCommandRouter.shared
        guard router.pendingDraft == nil else {
            throw AgentError(.busy, "The user is reviewing another app request in AppPlanter. Try again in a little while.")
        }
        let status = try requestBook.open(kind: .registerApp, client: clientName, note: "Asked the user to review registering \(draft.name) (\(draft.workingDirectory)) in AppPlanter.")
        let accepted = router.submitAgentDraft(draft) { [weak self] appID in
            self?.requestBook.finish(status.id, approved: appID != nil, appID: appID?.uuidString,
                                     note: appID != nil ? "The user registered the app." : "The user did not add the app.")
        }
        if !accepted {
            requestBook.finish(status.id, approved: false, note: "Another app request was being reviewed.")
            throw AgentError(.busy, "The user is reviewing another app request in AppPlanter. Try again in a little while.")
        }
        return status
    }

    /// ドメインの依頼。開発用の名前だけを受け、書く行を見せて確かめる。
    private func openDomainRequest(_ app: DevApp, hostname raw: String, clientName: String, sources: Sources) throws(AgentError) -> AgentRequestStatus {
        guard sources.hostsHelper.status == .enabled else {
            throw AgentError(.hostsUnavailable, "The hosts helper is not installed or approved, so AppPlanter cannot change /etc/hosts. Ask the user to check the Hosts tab.")
        }
        let hostname = try AgentDomainRequest.validate(hostname: raw, app: app, configuration: sources.hosts.configuration)
        let status = try requestBook.open(kind: .domain, appID: app.id.uuidString, client: clientName,
                                          note: "Asked the user to give \(app.name) the domain \(hostname).")
        let hosts = sources.hosts
        Task { @MainActor [weak self] in
            await Task.yield()
            let answer = confirmAgentRequest(
                title: String(format: String(localized: "“%1$@” asks to give %2$@ the domain %3$@"), clientName, app.name, hostname),
                message: String(localized: "These lines will be written to /etc/hosts and turned on:") + "\n\n127.0.0.1  \(hostname)\n::1  \(hostname)",
                confirmTitle: String(localized: "Add Domain")
            )
            guard let self else { return }
            if answer.ignoreClient { self.requestBook.ignore(clientName) }
            guard answer.confirmed else {
                self.requestBook.finish(status.id, approved: false, note: "The user declined.")
                return
            }
            let existing = hosts.configuration.appDomain(for: app.id)?.hostnames ?? []
            let failure = await hosts.attempt {
                HostsConfigurationEditing.settingAppDomain(app.id, enabled: true,
                    in: HostsConfigurationEditing.settingHostnames(existing + [hostname], forApp: app.id, in: $0))
            }
            if let failure {
                self.requestBook.finish(status.id, approved: false, note: AgentOperator.error(for: failure).message)
            } else {
                self.requestBook.finish(status.id, approved: true, note: "\(hostname) now points to this Mac.")
            }
        }
        return status
    }

    /// 停止の依頼。そのとき待ち受けているプロセスを見せ、Ports タブと同じ手順で止める。
    private func openStopRequest(port: Int, clientName: String, sources: Sources) async throws(AgentError) -> AgentRequestStatus {
        let processes = sources.processes
        let owners = sources.apps.apps.compactMap { app -> PortOwnerMatcher.RunningApp? in
            guard let pid = processes.launchedProcessID(for: app) else { return nil }
            return PortOwnerMatcher.RunningApp(id: app.id, name: app.name, pid: pid,
                                               detectedPort: PortOwnerMatcher.port(fromURLString: processes.resolvedURL(for: app)))
        }
        let ports = await Task.detached { PortManager.fetchListeningPorts() }.value
        let target = try AgentStopRequest.target(port: port, ports: ports, registeredOwners: owners)
        let status = try requestBook.open(kind: .stopProcess, client: clientName,
                                          note: "Asked the user to stop \(target.processName) (pid \(target.pid)) on port \(port).")
        let portManager = sources.ports
        Task { @MainActor [weak self] in
            await Task.yield()
            var details = String(format: String(localized: "Port %1$lld · %2$@ (pid %3$lld)"), Int64(target.port), target.processName, Int64(target.pid))
            if let command = target.commandLine, !command.isEmpty { details += "\n\(command)" }
            let answer = confirmAgentRequest(
                title: String(format: String(localized: "“%@” asks to stop a process AppPlanter did not start"), clientName),
                message: details + "\n\n" + String(localized: "AppPlanter asks it to quit, and forces it only if the same process is still listening a few seconds later."),
                confirmTitle: String(localized: "Stop Process")
            )
            guard let self else { return }
            if answer.ignoreClient { self.requestBook.ignore(clientName) }
            guard answer.confirmed else {
                self.requestBook.finish(status.id, approved: false, note: "The user declined.")
                return
            }
            // 利用者が答えるまでの間に PID が再利用されているかもしれないので、止める直前に確かめ直す。
            switch await portManager.terminateProcess(target) {
            case .requested:
                self.requestBook.finish(status.id, approved: true, note: "Asked \(target.processName) (pid \(target.pid)) to stop.")
            case .noLongerListening:
                self.requestBook.finish(status.id, approved: true,
                                        note: "The user allowed it, but \(target.processName) (pid \(target.pid)) was no longer listening on port \(target.port), so nothing was stopped.")
            case .failed:
                self.requestBook.finish(status.id, approved: true,
                                        note: "The user allowed it, but AppPlanter could not stop \(target.processName) (pid \(target.pid)).")
            }
        }
        return status
    }

    // MARK: - 誰が起動したか

    /// エージェントが起動した実行を記録する。起動できなかったときは何もしない。
    private func recordLaunch(of app: DevApp, by client: AgentClientInfo?, connection: UUID, sources: Sources) {
        guard let pid = sources.processes.launchedProcessID(for: app) else { return }
        launches.record(app: app.id, connection: connection, client: Self.clientName(client),
                        isSession: client?.mode == AgentClientInfo.mcpMode, pid: pid)
    }

    /// いまも同じ実行が続いていれば、そのアプリを起動したエージェントの名前。
    func startedBy(_ app: DevApp) -> String? {
        launches.startedBy(app: app.id, currentPID: sources?.processes.launchedProcessID(for: app))
    }

    /// エージェントの接続が切れたとき。設定が ON なら、その接続が起動して、いまも同じ実行が続いている
    /// アプリだけを止める（人が起動し直したもの、人が起動したものは止めない）。
    private func connectionClosed(_ connection: UUID) {
        defer { launches.forget(connection: connection) }
        guard let sources, sources.settings.agentStopOnDisconnect, sources.settings.agentOperateEnabled,
              sources.settings.agentAccessEnabled else { return }
        let apps = sources.apps.apps
        var pids: [UUID: Int] = [:]
        for app in apps { if let pid = sources.processes.launchedProcessID(for: app) { pids[app.id] = pid } }
        for id in launches.appsToStop(afterDisconnecting: connection, currentPIDs: pids) {
            guard let app = apps.first(where: { $0.id == id }) else { continue }
            let client = launches.launches[id]?.client ?? AgentConstants.toolExecutableName
            sources.processes.stop(app: app)
            AgentAuditLog.stopOnDisconnect(client: client, appName: app.name)
            let entry = ActivityEntry(date: Date(), client: client, method: "stop_on_disconnect: \(app.name)", failure: nil)
            activity.insert(entry, at: 0)
            if activity.count > Self.activityLimit { activity.removeLast(activity.count - Self.activityLimit) }
        }
    }

    /// 名前は自己申告なので、確認の画面に出す前に整える（`AgentClientName`）。
    private static func clientName(_ client: AgentClientInfo?) -> String {
        AgentClientName.sanitized(client?.name, fallback: AgentConstants.toolExecutableName)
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
            logAccessEnabled: { sources.settings.agentLogAccessEnabled },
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
        let client = Self.clientName(request.client)
        AgentAuditLog.call(client: client, method: request.method, params: request.params, failure: failure)
        let entry = ActivityEntry(date: Date(), client: client,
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
                url: AgentURLDisclosure.url(
                    processes.resolvedURL(
                        for: app,
                        preferredHost: sources.hosts.activeHostname(for: app.id),
                        httpsPort: sources.https.activePort(for: app.id)
                    ),
                    fromLog: processes.detectedURLByAppID[app.id] != nil,
                    logAccessEnabled: sources.settings.agentLogAccessEnabled
                ),
                detectedURL: processes.resolvedURL(for: app),
                domains: enabled ? (binding?.hostnames ?? []) : [],
                usesHTTPS: enabled && binding?.usesHTTPS == true,
                logFile: processes.expectedLogFileURL(for: app),
                runStart: processes.runStartDate(for: app),
                startedBy: launches.startedBy(app: app.id, currentPID: processes.launchedProcessID(for: app))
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

/// 依頼の確認。既定のボタンは取りやめで、Return では実行しない。「無視する」を選ぶと、終了するまで
/// そのエージェントの依頼を画面を出さずに断る。
@MainActor
private func confirmAgentRequest(title: String, message: String, confirmTitle: String) -> (confirmed: Bool, ignoreClient: Bool) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message + "\n\n" + String(localized: "The agent's name is reported by the agent itself.")
    alert.alertStyle = .warning
    alert.addButton(withTitle: String(localized: "Cancel"))
    alert.addButton(withTitle: confirmTitle)
    alert.showsSuppressionButton = true
    alert.suppressionButton?.title = String(localized: "Ignore requests from this agent until AppPlanter quits")
    NSApp.activate(ignoringOtherApps: true)
    let confirmed = alert.runModal() == .alertSecondButtonReturn
    return (confirmed, alert.suppressionButton?.state == .on)
}
