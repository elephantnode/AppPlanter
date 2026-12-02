import Foundation

/// エージェントがアプリを起動する前に、そのアプリが使うはずのポートが空いているかを確かめる。
///
/// dev サーバーは、ポートが使われていると黙って次の番号（3000 → 3001）に逃げることが多い。そうなると
/// エージェントは 3000 番の古いサーバーを見て「直らない」と誤る。だから使われていれば起動せず、
/// 何が使っているかを返す。そのプロセスを止めるかどうかは人が決める。
nonisolated enum AgentPortConflict {

    /// アプリが使うはずのポート。固定 URL がループバックならそのポート、無ければ前回ログから見つけたポート。
    static func expectedPort(configuredURL: String?, lastDetectedPort: Int?) -> Int? {
        if let configuredURL, let port = loopbackPort(configuredURL) { return port }
        return lastDetectedPort
    }

    /// `port` を使っている、このアプリのものではないプロセス。空いていれば nil。
    ///
    /// - Parameter ownProcessGroups: このアプリのプロセスグループ（動いていれば起動したときの pid）。
    static func blocker(port: Int?, ports: [PortInfo], ownProcessGroups: Set<Int>) -> PortInfo? {
        guard let port else { return nil }
        return ports.first { info in
            info.port == port && !ownProcessGroups.contains(info.processGroupID) && !ownProcessGroups.contains(info.pid)
        }
    }

    static func describe(_ blocker: PortInfo) -> String {
        var text = "Port \(blocker.port) is already used by \(blocker.processName) (pid \(blocker.pid))"
        if let command = blocker.commandLine, !command.isEmpty { text += ": \(command)" }
        return text + ". AppPlanter did not start the app, so it would not move to another port. Tell the user; do not kill that process yourself."
    }

    private static func loopbackPort(_ urlString: String) -> Int? {
        guard let host = URLComponents(string: urlString)?.host?.lowercased(),
              LocalURLRewriter.loopbackHosts.contains(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))) else { return nil }
        return PortOwnerMatcher.port(fromURLString: urlString)
    }
}

/// 起動したアプリの準備ができたか。`BrowserLaunchService.openWhenReady` と同じ考え方で決める。
nonisolated enum AgentReadiness {

    enum Check: Equatable {
        case ready
        /// このポートが応答するかを確かめる。
        case probe(port: UInt16)
        case notYet
    }

    /// - Parameter elapsed: 起動してからの秒数。
    static func check(detectedURL: String?, configuredURL: String?, elapsed: TimeInterval, grace: TimeInterval = 3) -> Check {
        switch BrowserLaunchPolicy.readiness(detectedURL: detectedURL, configuredURL: configuredURL) {
        case .now: return .ready
        case .afterGrace: return elapsed >= grace ? .ready : .notYet
        case .whenListening(let port): return .probe(port: port)
        case .unknown: return .notYet
        }
    }

    /// 待つ秒数。指定が無ければ 45 秒、1〜120 秒に収める。
    static func timeout(_ requested: Int?) -> TimeInterval {
        TimeInterval(min(max(requested ?? 45, 1), 120))
    }
}
