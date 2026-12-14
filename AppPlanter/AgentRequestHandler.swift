import Foundation

/// 要求に答えるために、main actor の上でストアから写し取った値。
///
/// 答えを作る `AgentRequestHandler` はこれだけを見るので、main actor やストアなしにテストできる。
nonisolated struct AgentSnapshot: Sendable {
    struct App: Sendable {
        var app: DevApp
        var groupName: String?
        var isRunning: Bool
        var pid: Int?
        var lastOutcome: ProcessRunOutcome?
        /// 開くときの URL（ドメインと HTTPS を反映したもの）。
        var url: String?
        /// ログから見つけた URL か、登録した URL（ポートの持ち主の判定に使う）。
        var detectedURL: String?
        var domains: [String]
        var usesHTTPS: Bool
        var logFile: URL?
        var runStart: Date?
        /// エージェントが起動した実行なら、そのクライアント名。
        var startedBy: String? = nil
    }

    var apps: [App]
    var hosts: HostsConfiguration
    var hostsFileStatus: HostsReconciler.Status?
    var appVersion: String
    var accessEnabled: Bool
    var logAccessEnabled: Bool
    var termsAccepted: Bool
    var operateEnabled: Bool = false
    /// `export_logs` の書き出し先。テストでは一時フォルダにする。
    var exportsDirectory: URL = LogExport.exportsDirectory
}

/// ソケットで受けた要求に答える。ログの読み取りと lsof はここで行うので、main actor の外で呼ぶ。
nonisolated enum AgentRequestHandler {

    static func handle(
        _ request: AgentRequest,
        snapshot: AgentSnapshot,
        ports: () -> [PortInfo] = { PortManager.fetchListeningPorts() },
        workingDirectories: ([PortInfo]) -> [Int: String] = { PortManager.workingDirectories(of: $0) }
    ) -> AgentResponse {
        guard let method = AgentMethod(rawValue: request.method) else {
            return .failure(id: request.id, AgentError(.unknownMethod, "Unknown method: \(request.method)"))
        }
        if let denied = AgentPermissionPolicy.check(
            method: method,
            accessEnabled: snapshot.accessEnabled,
            logAccessEnabled: snapshot.logAccessEnabled,
            termsAccepted: snapshot.termsAccepted
        ) {
            return .failure(id: request.id, denied)
        }
        do {
            let result = try answer(method, params: request.params, snapshot: snapshot, ports: ports,
                                    workingDirectories: workingDirectories)
            return .success(id: request.id, result)
        } catch let error as AgentError {
            return .failure(id: request.id, error)
        } catch {
            return .failure(id: request.id, AgentError(.internal, error.localizedDescription))
        }
    }

    // MARK: - メソッドごとの答え

    private static func answer(
        _ method: AgentMethod,
        params: [String: JSONValue],
        snapshot: AgentSnapshot,
        ports: () -> [PortInfo],
        workingDirectories: ([PortInfo]) -> [Int: String]
    ) throws -> JSONValue {
        switch method {
        case .hello:
            return try JSONValue.encoding(AgentHello(
                protocolVersion: AgentConstants.protocolVersion,
                appVersion: snapshot.appVersion,
                methods: AgentMethod.allCases.map(\.rawValue),
                accessEnabled: snapshot.accessEnabled,
                logAccessEnabled: snapshot.logAccessEnabled,
                operateEnabled: snapshot.operateEnabled
            ))

        case .listApps:
            return try JSONValue.encoding(snapshot.apps.map { agentApp($0, includeCommand: false) })

        case .getApp:
            let entry = try app(named: try string("app", in: params), in: snapshot)
            return try JSONValue.encoding(agentApp(entry, includeCommand: true))

        case .findAppForPath:
            let path = try string("path", in: params)
            let result: AgentFindResult
            switch AgentAppMatcher.app(containing: path, in: snapshot.apps.map(\.app)) {
            case .found(let app):
                result = AgentFindResult(path: path, app: snapshot.apps.first { $0.app.id == app.id }.map { agentApp($0, includeCommand: false) })
            case .ambiguous(let apps):
                result = AgentFindResult(path: path, app: nil,
                                         note: "Several registered apps use this folder: \(apps.map(\.name).joined(separator: ", ")). Use get_app with one of these names.")
            case .none:
                if let worktree = worktreeOf(path: path, snapshot: snapshot, ports: ports) {
                    result = AgentFindResult(path: path, app: nil, worktreeOf: worktree,
                                             note: "This folder is a git worktree of the registered app \(worktree.appName). Ask to register it as an app of its own with request_register_worktree\(worktree.suggestedPort.map { " (port \($0) looks free)" } ?? "").")
                } else {
                    result = AgentFindResult(path: path, app: nil,
                                             note: "No registered app contains this path. Ask to register the project with request_register_app instead of starting a dev server yourself.")
                }
            }
            return try JSONValue.encoding(result)

        case .readLogs:
            let entry = try app(named: try string("app", in: params), in: snapshot)
            guard let logFile = entry.logFile else {
                throw AgentError(.internal, "The log folder is not available.")
            }
            let since = params["since"]?.stringValue.flatMap(LogTail.Cursor.init(text:))
            let chunk = try LogTail.read(
                fileURL: logFile,
                runStart: entry.runStart,
                since: since,
                maxLines: try integer("tail", in: params) ?? LogTail.defaultMaxLines,
                grep: params["grep"]?.stringValue
            )
            return try JSONValue.encoding(AgentLogChunk(
                app: entry.app.name, text: chunk.text, cursor: chunk.cursor.text,
                reset: chunk.reset, truncated: chunk.truncated, logFile: logFile.path
            ))

        case .exportLogs:
            let entry = try app(named: try string("app", in: params), in: snapshot)
            guard let logFile = entry.logFile else {
                throw AgentError(.internal, "The log folder is not available.")
            }
            var (text, truncated) = try LogExport.readTail(fileURL: logFile)
            if let lines = try integer("lines", in: params) {
                guard lines > 0 else { throw AgentError(.badRequest, "lines must be a positive number.") }
                let tail = LogExport.lastLines(text, count: lines)
                text = tail.text
                truncated = truncated || tail.truncated
            }
            let header = LogExport.Header(
                appName: entry.app.name, workingDirectory: entry.app.workingDirectory, command: entry.app.shellCommand,
                startedAt: entry.runStart,
                status: LogExport.statusDescription(ProcessRunOutcome.status(isRunning: entry.isRunning, last: entry.lastOutcome)),
                url: entry.url, logFile: logFile.path, exportedAt: Date()
            )
            let url = try LogExport.write(LogExport.document(header: header, logText: text, truncated: truncated),
                                          appName: entry.app.name, directory: snapshot.exportsDirectory)
            let lineCount = text.split(separator: "\n", omittingEmptySubsequences: false).count - (text.hasSuffix("\n") ? 1 : 0)
            return try JSONValue.encoding(AgentLogExport(app: entry.app.name, path: url.path,
                                                         lines: max(lineCount, 0), truncated: truncated))

        case .listPorts:
            let running = snapshot.apps.compactMap { entry -> PortOwnerMatcher.RunningApp? in
                guard let pid = entry.pid else { return nil }
                return PortOwnerMatcher.RunningApp(
                    id: entry.app.id, name: entry.app.name, pid: pid,
                    detectedPort: PortOwnerMatcher.port(fromURLString: entry.detectedURL)
                )
            }
            let registeredOnly = params["registered_only"]?.boolValue ?? false
            let listening = ports()
            let strays = StrayServerFinder.find(ports: listening, workingDirectories: workingDirectories(listening),
                                                apps: snapshot.apps.map(\.app), owners: running)
            let list = listening.compactMap { port -> AgentPort? in
                let owner = PortOwnerMatcher.owner(of: port, in: running)
                if registeredOnly && owner == nil { return nil }
                let stray = strays.first { $0.pid == port.pid && $0.port == port.port }
                // コマンドラインは、登録アプリのものか、登録アプリのフォルダで動くものだけ返す。
                // ほかのプロセス（ほかのユーザーのものも含む）の引数には、トークンやパスワードが入りうる（脅威モデル T09a）。
                let command = owner != nil || stray != nil ? port.commandLine : nil
                return AgentPort(port: port.port, pid: port.pid, processName: port.processName,
                                 command: command, appID: owner?.id.uuidString, appName: owner?.name,
                                 strayAppName: stray?.appName)
            }
            return try JSONValue.encoding(list)

        case .listStrayServers:
            let running = runningApps(snapshot)
            let listening = ports()
            let strays = StrayServerFinder.find(ports: listening, workingDirectories: workingDirectories(listening),
                                                apps: snapshot.apps.map(\.app), owners: running)
            return try JSONValue.encoding(strays.map {
                AgentStrayServer(port: $0.port, pid: $0.pid, processName: $0.processName, command: $0.command,
                                 workingDirectory: $0.workingDirectory, appID: $0.appID.uuidString, appName: $0.appName)
            })

        case .getHostsState:
            return try JSONValue.encoding(hostsState(snapshot))

        case .startApp, .stopApp, .restartApp, .openInEditor, .openInTerminal, .openInBrowser,
             .setDomainEnabled, .setHostsProfileEnabled,
             .requestRegisterApp, .requestRegisterWorktree, .requestDomain, .requestStopProcess, .getRequest:
            // 操作はストアを変えるので、main actor の上で AgentService（AgentOperator）が受け持つ。
            throw AgentError(.internal, "\(method.rawValue) is handled on the main actor.")
        }
    }

    // MARK: - 組み立て

    /// パスが登録アプリの git worktree の中にあれば、その情報。
    static func worktreeOf(path: String, snapshot: AgentSnapshot, ports: () -> [PortInfo],
                           inspect: (String) -> GitWorktree.Info? = { GitWorktree.inspect(path: $0) }) -> AgentWorktreeInfo? {
        guard let info = inspect(path),
              case .found(let app) = AgentAppMatcher.app(containing: info.mainDirectory, in: snapshot.apps.map(\.app)),
              let entry = snapshot.apps.first(where: { $0.app.id == app.id }) else { return nil }
        let base = PortOwnerMatcher.port(fromURLString: entry.detectedURL ?? app.localURL)
        return AgentWorktreeInfo(appID: app.id.uuidString, appName: app.name, branch: info.branch,
                                 worktreeDirectory: info.worktreeDirectory,
                                 suggestedPort: base == nil ? nil : AgentPortConflict.freePort(after: base, ports: ports()))
    }

    static func runningApps(_ snapshot: AgentSnapshot) -> [PortOwnerMatcher.RunningApp] {
        snapshot.apps.compactMap { entry in
            guard let pid = entry.pid else { return nil }
            return PortOwnerMatcher.RunningApp(id: entry.app.id, name: entry.app.name, pid: pid,
                                               detectedPort: PortOwnerMatcher.port(fromURLString: entry.detectedURL))
        }
    }

    static func agentApp(_ entry: AgentSnapshot.App, includeCommand: Bool) -> AgentApp {
        AgentApp(
            id: entry.app.id.uuidString,
            name: entry.app.name,
            workingDirectory: entry.app.workingDirectory,
            group: entry.groupName,
            status: ProcessRunOutcome.status(isRunning: entry.isRunning, last: entry.lastOutcome),
            pid: entry.isRunning ? entry.pid : nil,
            url: entry.url,
            domains: entry.domains,
            usesHTTPS: entry.usesHTTPS,
            logFile: entry.logFile?.path ?? "",
            command: includeCommand ? entry.app.shellCommand : nil,
            startedAt: entry.isRunning ? entry.runStart.map { ISO8601DateFormatter().string(from: $0) } : nil,
            startedBy: entry.isRunning ? entry.startedBy : nil
        )
    }

    static func hostsState(_ snapshot: AgentSnapshot) -> AgentHostsState {
        let names = Dictionary(snapshot.apps.map { ($0.app.id, $0.app.name) }, uniquingKeysWith: { first, _ in first })
        let groups = Dictionary(snapshot.hosts.groups.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let status: String
        switch snapshot.hostsFileStatus {
        case .inSync?: status = "inSync"
        case .outOfSync?: status = "outOfSync"
        case .brokenMarkers?: status = "brokenMarkers"
        case nil: status = "unreadable"
        }
        return AgentHostsState(
            fileStatus: status,
            appDomains: snapshot.hosts.appDomains.map {
                AgentHostsState.AppDomain(appID: $0.appID.uuidString, appName: names[$0.appID],
                                          hostnames: $0.hostnames, enabled: $0.isEnabled, usesHTTPS: $0.usesHTTPS)
            },
            profiles: snapshot.hosts.profiles.map {
                AgentHostsState.Profile(id: $0.id.uuidString, name: $0.name, group: groups[$0.groupID],
                                        enabled: $0.isEnabled, entries: $0.entries.map { "\($0.address)  \($0.hostname)" })
            }
        )
    }

    /// 整数の引数。無ければ nil。整数として読めない値（小数、`Int` に入らない数など）は断る。
    static func integer(_ key: String, in params: [String: JSONValue]) throws(AgentError) -> Int? {
        guard let value = params[key] else { return nil }
        guard let number = value.intValue else {
            throw AgentError(.badRequest, "\(key) must be a whole number within range.")
        }
        return number
    }

    private static func string(_ key: String, in params: [String: JSONValue]) throws -> String {
        guard let value = params[key]?.stringValue, !value.isEmpty else {
            throw AgentError(.badRequest, "Missing argument: \(key)")
        }
        return value
    }

    private static func app(named reference: String, in snapshot: AgentSnapshot) throws -> AgentSnapshot.App {
        switch AgentAppMatcher.app(named: reference, in: snapshot.apps.map(\.app)) {
        case .found(let app):
            guard let entry = snapshot.apps.first(where: { $0.app.id == app.id }) else { break }
            return entry
        case .ambiguous(let apps):
            throw AgentError(.ambiguousApp, "Several apps are named \(reference). Use one of these ids: \(apps.map(\.id.uuidString).joined(separator: ", ")).")
        case .none:
            break
        }
        throw AgentError(.unknownApp, "No registered app is named \(reference). Call list_apps to see the names.")
    }
}
