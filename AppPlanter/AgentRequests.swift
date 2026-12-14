import Foundation

/// エージェントからの依頼（段階 C）の一覧。依頼は毎回、利用者が AppPlanter の画面で確かめる。
///
/// 依頼を受けたらすぐに `pending` を返し、結果は `get_request` で見てもらう（返事を待つと、エージェントの
/// 呼び出しが時間切れになるため）。確かめている依頼がある間は、新しい依頼を受けない。利用者が見ている
/// 内容を差し替えないため（`URLCommandRouter` が、シートを出している間に届いた URL を捨てるのと同じ）。
/// 一覧はメモリにだけ持つ。
nonisolated struct AgentRequestBook {

    static let limit = 50

    private(set) var requests: [AgentRequestStatus] = []
    /// 「AppPlanter を終了するまで無視する」を選んだクライアント名。
    private(set) var ignoredClients: Set<String> = []
    /// 依頼 id ごとの、依頼したクライアント名。統合ログに残すためだけに持つ（`AgentAuditLog`）。
    /// `AgentRequestStatus` には入れない。それはエージェントに返すもので、ほかのエージェントの名前を見せないため。
    private(set) var clients: [String: String] = [:]

    var hasPending: Bool { requests.contains { $0.status == .pending } }

    /// 依頼を受ける。確かめている依頼があれば `busy` で断る。
    mutating func open(kind: AgentRequestStatus.Kind, appID: String? = nil, client: String? = nil, note: String? = nil,
                       id: String = UUID().uuidString) throws(AgentError) -> AgentRequestStatus {
        guard !hasPending else {
            throw AgentError(.busy, "The user is reviewing another request in AppPlanter. Try again in a little while.")
        }
        let request = AgentRequestStatus(id: id, kind: kind, status: .pending, appID: appID, note: note)
        requests.insert(request, at: 0)
        if let client { clients[id] = client }
        if requests.count > Self.limit {
            for dropped in requests[Self.limit...] { clients[dropped.id] = nil }
            requests.removeLast(requests.count - Self.limit)
        }
        return request
    }

    /// 利用者の答えを記録する。知らない id、すでに答えた依頼なら何もしない。
    mutating func finish(_ id: String, approved: Bool, appID: String? = nil, note: String? = nil) {
        guard let index = requests.firstIndex(where: { $0.id == id }), requests[index].status == .pending else { return }
        requests[index].status = approved ? .approved : .declined
        if let appID { requests[index].appID = appID }
        if let note { requests[index].note = note }
    }

    func status(of id: String) -> AgentRequestStatus? {
        requests.first { $0.id == id }
    }

    mutating func ignore(_ client: String) {
        ignoredClients.insert(client)
    }
}

/// 登録の依頼を、URL スキーム（`plant add`）とまったく同じ確かめ方で下書きにする。
@MainActor
enum AgentRegistrationDraft {

    /// 引数から `appplanter://add?…` を組み立てて `URLCommandParser` に通す。コマンドが無ければ推測する。
    static func make(dir: String, name: String?, command: String?, url: String?, group: String?,
                     requester: String, suggestCommand: @MainActor (URL) -> String? = ProjectCommandDetector.suggestedCommand(at:)) throws(AgentError) -> DevAppDraft {
        var components = URLComponents()
        components.scheme = URLCommandParser.scheme
        components.host = "add"
        var items = [URLQueryItem(name: "dir", value: dir)]
        if let name, !name.isEmpty { items.append(URLQueryItem(name: "name", value: name)) }
        if let command, !command.isEmpty { items.append(URLQueryItem(name: "cmd", value: command)) }
        if let url, !url.isEmpty { items.append(URLQueryItem(name: "url", value: url)) }
        if let group, !group.isEmpty { items.append(URLQueryItem(name: "group", value: group)) }
        components.queryItems = items
        guard let built = components.url else { throw AgentError(.badRequest, "The request could not be read.") }

        let parsed: URLCommand
        do {
            parsed = try URLCommandParser.parse(built)
        } catch {
            throw AgentError(.badRequest, error.localizedDescription)
        }
        switch parsed {
        case .addApp(var draft):
            if draft.shellCommand.isEmpty {
                draft.shellCommand = suggestCommand(URL(fileURLWithPath: draft.workingDirectory)) ?? ""
            }
            draft.requester = requester
            return draft
        }
    }
}

/// worktree の派生アプリの下書き。元のアプリから作り、URL スキームと同じ確かめ方を通す。
@MainActor
enum AgentWorktreeDraft {

    static func make(original: DevApp, info: GitWorktree.Info, groupName: String?, port: Int?,
                     requester: String) throws(AgentError) -> DevAppDraft {
        if let port, !(1...65_535).contains(port) {
            throw AgentError(.badRequest, "port must be between 1 and 65535.")
        }
        let command = port.map { "PORT=\($0) \(original.shellCommand)" } ?? original.shellCommand
        // 固定の URL はポートが違うので引き継がない。起動後にログから見つける。
        return try AgentRegistrationDraft.make(
            dir: info.worktreeDirectory, name: GitWorktree.derivedName(appName: original.name, info: info),
            command: command, url: nil, group: groupName, requester: requester, suggestCommand: { _ in nil }
        )
    }
}

/// ドメインの依頼を確かめる。エージェントが依頼できるのは、開発用の名前だけ。
nonisolated enum AgentDomainRequest {

    /// 正規化したホスト名。依頼できない名前なら理由を投げる。
    static func validate(hostname raw: String, app: DevApp, configuration: HostsConfiguration) throws(AgentError) -> String {
        let hostname = HostnameValidator.normalizedHostname(raw)
        guard !hostname.isEmpty, HostnameValidator.normalizedEntry(HostsEntry(address: "127.0.0.1", hostname: hostname)) != nil else {
            throw AgentError(.badRequest, "\(raw) is not a valid host name.")
        }
        guard HostsHelperPolicy.isDevelopmentHostname(hostname) else {
            throw AgentError(.badRequest, "Agents can only ask for development names: localhost, or names ending in .test, .localhost, .internal, .example, .invalid, or .home.arpa. Ask the user to add \(hostname) themselves.")
        }
        if configuration.appDomain(for: app.id)?.hostnames.contains(hostname) == true {
            throw AgentError(.badRequest, "\(app.name) already has the domain \(hostname). Turn it on with set_domain_enabled.")
        }
        if configuration.appDomains.contains(where: { $0.appID != app.id && $0.hostnames.contains(hostname) }) {
            throw AgentError(.badRequest, "Another registered app already uses \(hostname).")
        }
        if configuration.profiles.contains(where: { profile in profile.entries.contains { HostnameValidator.normalizedHostname($0.hostname) == hostname } }) {
            throw AgentError(.badRequest, "A hosts profile already uses \(hostname).")
        }
        return hostname
    }
}

/// 停止の依頼で、止める対象を決める。止められるのは、そのとき待ち受けているプロセスだけ。
nonisolated enum AgentStopRequest {

    static func target(port: Int, ports: [PortInfo], registeredOwners: [PortOwnerMatcher.RunningApp]) throws(AgentError) -> PortInfo {
        guard let listener = ports.first(where: { $0.port == port }) else {
            throw AgentError(.failed, "Nothing is listening on port \(port) now.")
        }
        if let owner = PortOwnerMatcher.owner(of: listener, in: registeredOwners) {
            throw AgentError(.badRequest, "Port \(port) belongs to the registered app \(owner.name). Use stop_app instead.")
        }
        return listener
    }
}
