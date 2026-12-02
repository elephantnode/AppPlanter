import Foundation

/// エージェントが起動したアプリの記録。誰が起動したかを表示し、接続が切れたときに止める対象を決める。
///
/// 記録は「接続・クライアント名・接続の種類・起動した pid」の組。アプリの今の pid が記録と違えば
/// （止まった、人が起動し直した）、その記録はもう無効とみなす。人が起動したものを止めないため。
nonisolated struct AgentLaunchLedger {

    struct Launch: Equatable {
        var connection: UUID
        var client: String
        /// MCP のときだけ、切断時の停止の対象にする。CLI の接続は 1 回の命令ごとにすぐ切れるため。
        var isSession: Bool
        var pid: Int
    }

    private(set) var launches: [UUID: Launch] = [:]

    mutating func record(app: UUID, connection: UUID, client: String, isSession: Bool, pid: Int) {
        launches[app] = Launch(connection: connection, client: client, isSession: isSession, pid: pid)
    }

    /// いまも同じ実行が続いていれば、起動したクライアントの名前。
    func startedBy(app: UUID, currentPID: Int?) -> String? {
        guard let launch = launches[app], let currentPID, launch.pid == currentPID else { return nil }
        return launch.client
    }

    /// `connection` が切れたときに止めるアプリ。MCP の接続が起動し、いまも同じ pid で動いているものだけ。
    func appsToStop(afterDisconnecting connection: UUID, currentPIDs: [UUID: Int]) -> [UUID] {
        launches.compactMap { app, launch in
            guard launch.connection == connection, launch.isSession, currentPIDs[app] == launch.pid else { return nil }
            return app
        }
        .sorted { $0.uuidString < $1.uuidString }
    }

    /// 切れた接続の記録を消す。止めなかったものも、もう誰の接続でもないので消す。
    mutating func forget(connection: UUID) {
        launches = launches.filter { $0.value.connection != connection }
    }
}
