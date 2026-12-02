import Foundation

// アプリとツール（appplanter-agent）がソケットでやり取りする要求と応答。1 行に 1 つの JSON を書く。

/// ソケットで呼べるメソッド。
nonisolated enum AgentMethod: String, CaseIterable, Codable, Sendable {
    case hello
    case listApps = "list_apps"
    case getApp = "get_app"
    case findAppForPath = "find_app_for_path"
    case readLogs = "read_logs"
    case listPorts = "list_ports"
    case getHostsState = "get_hosts_state"
    case exportLogs = "export_logs"
    case listStrayServers = "list_stray_servers"

    case startApp = "start_app"
    case stopApp = "stop_app"
    case restartApp = "restart_app"
    case openInEditor = "open_in_editor"
    case openInTerminal = "open_in_terminal"
    case openInBrowser = "open_in_browser"
    case setDomainEnabled = "set_domain_enabled"
    case setHostsProfileEnabled = "set_hosts_profile_enabled"

    case requestRegisterApp = "request_register_app"
    case requestRegisterWorktree = "request_register_worktree"
    case requestDomain = "request_domain"
    case requestStopProcess = "request_stop_process"
    case getRequest = "get_request"

    /// 何を許せば呼べるか（docs/AI_AGENTS.md の段階）。
    enum Tier: Sendable {
        /// 読むだけ。
        case read
        /// 登録済みのアプリを、人がボタンを押すのと同じ範囲で操作する。
        case operate
        /// 変更を依頼する。利用者が AppPlanter の画面で毎回確かめる。
        case request
    }

    var tier: Tier {
        switch self {
        case .hello, .listApps, .getApp, .findAppForPath, .readLogs, .listPorts, .getHostsState, .getRequest,
             .exportLogs, .listStrayServers: .read
        case .startApp, .stopApp, .restartApp, .openInEditor, .openInTerminal, .openInBrowser,
             .setDomainEnabled, .setHostsProfileEnabled: .operate
        case .requestRegisterApp, .requestRegisterWorktree, .requestDomain, .requestStopProcess: .request
        }
    }

    /// 依頼のスイッチが要るか。依頼そのものと、依頼の結果を見る `get_request`。
    var needsRequestsSwitch: Bool { tier == .request || self == .getRequest }

    /// ログの中身を返すか。ログは別のスイッチで許可する。
    var readsLogs: Bool { self == .readLogs || self == .exportLogs }

    /// 対象の登録アプリを `app` 引数で受けるか。アプリごとの除外の判定に使う。
    var targetsApp: Bool {
        switch self {
        case .getApp, .readLogs, .exportLogs, .startApp, .stopApp, .restartApp, .openInEditor, .openInTerminal,
             .openInBrowser, .setDomainEnabled, .requestDomain: true
        default: false
        }
    }
}

/// 要求を送ってきたクライアント（MCP なら Claude Code など）の名乗り。記録と表示にだけ使い、信用はしない。
nonisolated struct AgentClientInfo: Codable, Equatable, Sendable {
    var name: String
    var version: String?
    /// `mcp`（接続が続く）か `cli`（1 回の命令ごとに切れる）。切断時の停止は mcp だけが対象。
    var mode: String?

    static let mcpMode = "mcp"
    static let cliMode = "cli"
}

nonisolated struct AgentRequest: Codable, Equatable, Sendable {
    var id: Int
    var method: String
    var params: [String: JSONValue]
    var client: AgentClientInfo?

    init(id: Int, method: AgentMethod, params: [String: JSONValue] = [:], client: AgentClientInfo? = nil) {
        self.id = id
        self.method = method.rawValue
        self.params = params
        self.client = client
    }
}

nonisolated struct AgentError: Codable, Equatable, Error, Sendable {
    enum Code: String, Codable, Sendable {
        /// 設定 > AI エージェントでアクセスが OFF。
        case accessDisabled
        /// ログの読み取りが OFF。
        case logAccessDisabled
        /// 利用規約に同意していない。
        case termsNotAccepted
        case unknownMethod
        case unknownApp
        /// 名前やフォルダが複数のアプリに当てはまる。
        case ambiguousApp
        case versionMismatch
        case badRequest
        /// 設定 > AI エージェントで、起動・停止が OFF。
        case operateDisabled
        /// このクライアントは、まだ操作を許可されていない。AppPlanter が利用者に確認を出した。
        case approvalRequired
        /// 利用者がこのクライアントの操作を断った。
        case clientDenied
        /// このアプリは、エージェントに操作させない設定。
        case appExcluded
        /// アプリが使うはずのポートを、ほかのプロセスが使っている。
        case portInUse
        /// hosts を書けない（ヘルパーが無い、適用中など）。
        case hostsUnavailable
        /// 操作が失敗した（起動できない、開けないなど）。
        case failed
        /// 設定 > AI エージェントで、依頼の受け付けが OFF。
        case requestsDisabled
        /// 利用者がほかの依頼を確かめている。少し待ってから送り直す。
        case busy
        case `internal`
    }

    var code: Code
    var message: String

    init(_ code: Code, _ message: String) {
        self.code = code
        self.message = message
    }
}

nonisolated struct AgentResponse: Codable, Equatable, Sendable {
    var id: Int
    var result: JSONValue?
    var error: AgentError?

    static func success(id: Int, _ result: JSONValue) -> AgentResponse {
        AgentResponse(id: id, result: result, error: nil)
    }

    static func failure(id: Int, _ error: AgentError) -> AgentResponse {
        AgentResponse(id: id, result: nil, error: error)
    }
}

// MARK: - 結果の型

nonisolated struct AgentHello: Codable, Equatable, Sendable {
    var protocolVersion: Int
    var appVersion: String
    var methods: [String]
    var accessEnabled: Bool
    var logAccessEnabled: Bool
    /// 起動・停止などの操作が ON か。1.1.0 のアプリは返さない。
    var operateEnabled: Bool?
}

/// アプリの状態。文字列の状態表示（`ProcessManager.statusTextByAppID`）ではなく、決まった形で返す。
nonisolated struct AgentAppStatus: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case running
        case stopped
        /// 止める操作をしていないのに 0 以外で終わった。
        case crashed
        /// 起動できなかった（フォルダが無い、コマンドが空など）。
        case failedToStart
    }

    var kind: Kind
    var exitCode: Int32?
    var message: String?
}

nonisolated struct AgentApp: Codable, Equatable, Sendable {
    var id: String
    var name: String
    var workingDirectory: String
    var group: String?
    var status: AgentAppStatus
    var pid: Int?
    /// 開くときに使う URL。ドメインと HTTPS が有効なら、それを反映したもの。
    var url: String?
    /// hosts で有効になっているドメイン。
    var domains: [String]
    var usesHTTPS: Bool
    var logFile: String
    /// 登録したコマンド。`get_app` でだけ返す。
    var command: String?
    /// 今の実行を始めた時刻（ISO 8601）。
    var startedAt: String?
    /// エージェントが起動した実行なら、そのクライアント名。
    var startedBy: String?
}

/// 操作の結果。
nonisolated struct AgentOperationResult: Codable, Equatable, Sendable {
    /// 操作した後のアプリ。
    var app: AgentApp?
    /// 起動して待ったとき、準備ができたか。
    var ready: Bool?
    /// 開ける URL。
    var url: String?
    var note: String?
    /// すぐ落ちたときの、ログの末尾。
    var logTail: String?
}

/// 依頼の状態。依頼を受けたときと、`get_request` で返す。
nonisolated struct AgentRequestStatus: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case registerApp
        case domain
        case stopProcess
    }

    enum State: String, Codable, Sendable {
        /// 利用者が確かめている。
        case pending
        case approved
        /// 利用者が取りやめた。
        case declined
    }

    var id: String
    var kind: Kind
    var status: State
    /// 登録やドメインの依頼で、対象になったアプリ。
    var appID: String?
    var note: String?
}

/// 登録アプリの git worktree。
nonisolated struct AgentWorktreeInfo: Codable, Equatable, Sendable {
    /// 元の登録アプリ。
    var appID: String
    var appName: String
    var branch: String?
    var worktreeDirectory: String
    /// 派生アプリに使えそうな、空いているポート（元のアプリのポートの次から）。
    var suggestedPort: Int?
}

nonisolated struct AgentFindResult: Codable, Equatable, Sendable {
    var path: String
    var app: AgentApp?
    /// パスが登録アプリの git worktree の中にあるとき。
    var worktreeOf: AgentWorktreeInfo?
    /// 見つからない、または複数に当てはまるときの説明。
    var note: String?
}

nonisolated struct AgentLogChunk: Codable, Equatable, Sendable {
    var app: String
    var text: String
    /// 次に `since` に渡すと、ここから後の出力だけを読める。
    var cursor: String
    /// 渡されたカーソルが使えなかった（実行し直した、ファイルが移った）ので、末尾から読み直した。
    var reset: Bool
    /// 上限を超えたので、古い側を省いた。
    var truncated: Bool
    var logFile: String
}

/// `export_logs` で書き出したファイル。
nonisolated struct AgentLogExport: Codable, Equatable, Sendable {
    var app: String
    /// 書き出したファイル。持ち主だけが読める（0600）。新しい順に 20 件だけ残る。
    var path: String
    var lines: Int
    /// 上限（指定した行数か 2 MB）を超えたので、古い側を省いた。
    var truncated: Bool
}

nonisolated struct AgentPort: Codable, Equatable, Sendable {
    var port: Int
    var pid: Int
    var processName: String
    var command: String?
    /// このポートを使っている登録アプリ。AppPlanter が起動していないプロセスなら nil。
    var appID: String?
    var appName: String?
    /// AppPlanter が起動していないが、この登録アプリのフォルダで動いている（持ち主のいない dev サーバー）。
    var strayAppName: String?
}

/// 登録アプリのフォルダで動いているのに、AppPlanter が起動していないサーバー。
nonisolated struct AgentStrayServer: Codable, Equatable, Sendable {
    var port: Int
    var pid: Int
    var processName: String
    var command: String?
    var workingDirectory: String
    var appID: String
    var appName: String
}

nonisolated struct AgentHostsState: Codable, Equatable, Sendable {
    struct AppDomain: Codable, Equatable, Sendable {
        var appID: String
        var appName: String?
        var hostnames: [String]
        var enabled: Bool
        var usesHTTPS: Bool
    }

    struct Profile: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var group: String?
        var enabled: Bool
        /// `127.0.0.1  myapp.test` の形の行。
        var entries: [String]
    }

    /// `inSync` / `outOfSync` / `brokenMarkers` / `unreadable`。
    var fileStatus: String
    var appDomains: [AppDomain]
    var profiles: [Profile]
}
