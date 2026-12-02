import Foundation
import Darwin

/// プロセスの作業フォルダ（cwd）。読めるのは自分のユーザーのプロセスだけで、読めなければ nil。
nonisolated enum ProcessWorkingDirectory {

    static func path(pid: Int) -> String? {
        guard pid > 0 else { return nil }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(Int32(pid), PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }
}

/// 登録アプリのフォルダの中で動いているのに、AppPlanter が起動していないサーバー。
///
/// エージェントや人がターミナルで起動して、そのまま残したものが多い。ポートを使ったままになり、
/// 次に起動したサーバーを別のポートに逃がす。ここでは見つけるだけで、止めるのは今までどおり
/// 確認を通す（Ports タブの停止、エージェントの request_stop_process）。
nonisolated struct StrayServer: Equatable, Sendable {
    var port: Int
    var pid: Int
    var processName: String
    var command: String?
    var workingDirectory: String
    var appID: UUID
    var appName: String
}

nonisolated enum StrayServerFinder {

    /// - Parameters:
    ///   - workingDirectories: pid ごとの作業フォルダ。読めなかった pid は入れない。
    ///   - owners: AppPlanter が起動したアプリ（これらのプロセスは出さない）。
    ///   - home: ホームフォルダ。ホームや `/` そのものを作業フォルダにしたアプリは照合に使わない
    ///     （ほとんどのプロセスが当てはまってしまうため）。
    static func find(
        ports: [PortInfo],
        workingDirectories: [Int: String],
        apps: [DevApp],
        owners: [PortOwnerMatcher.RunningApp],
        home: String = FileManager.default.homeDirectoryForCurrentUser.path,
        resolve: (String) -> String = AgentAppMatcher.resolvedPath
    ) -> [StrayServer] {
        let resolvedHome = resolve(home)
        let candidates = apps.filter { app in
            let folder = resolve(app.workingDirectory)
            return folder != "/" && folder != resolvedHome
        }
        guard !candidates.isEmpty else { return [] }

        var seen = Set<String>()
        var result: [StrayServer] = []
        for port in ports where PortOwnerMatcher.owner(of: port, in: owners) == nil {
            guard let cwd = workingDirectories[port.pid] else { continue }
            let app: DevApp
            switch AgentAppMatcher.app(containing: cwd, in: candidates, resolve: resolve) {
            case .found(let match): app = match
            case .ambiguous(let matches): app = matches[0]
            case .none: continue
            }
            guard seen.insert("\(port.pid):\(port.port)").inserted else { continue }
            result.append(StrayServer(port: port.port, pid: port.pid, processName: port.processName,
                                      command: port.commandLine, workingDirectory: cwd, appID: app.id, appName: app.name))
        }
        return result
    }
}
