import Foundation

/// LISTEN 中のポートを、AppPlanter に登録済みのアプリへ結びつける。
///
/// lsof が返すのは `node` のような実行ファイル名だけなので、それだけでは
/// どのプロジェクトが 3000 番を握っているのか分からない。ここでは
/// AppPlanter 自身が起動したプロセスの情報と突き合わせて持ち主を決める。
nonisolated enum PortOwnerMatcher {
    /// 突き合わせに使う、起動中アプリのスナップショット。
    struct RunningApp: Equatable {
        let id: UUID
        let name: String
        /// AppPlanter が起動したプロセス（`/bin/zsh -c ...`）の PID。
        /// Foundation の `Process` は子を新しいプロセスグループに置き、その子が
        /// リーダーになるので、この PID はプロセスグループ ID でもある。
        let pid: Int
        /// ログから検出した localhost URL のポート。
        let detectedPort: Int?
    }

    /// ポートの持ち主を返す。該当が無ければ nil。
    static func owner(of port: PortInfo, in runningApps: [RunningApp]) -> RunningApp? {
        // 1. プロセスグループ一致。`npm run dev` のように zsh が別プロセスを
        //    起こす場合、LISTEN しているのは孫だが、グループ ID は起動時の
        //    PID のまま引き継がれる。
        if let owner = runningApps.first(where: { $0.pid == port.processGroupID || $0.pid == port.pid }) {
            return owner
        }

        // 2. ログから検出した URL のポート一致。プロセスグループを抜けて
        //    動くもの（Docker 越しなど）はこちらでしか拾えない。
        return runningApps.first { $0.detectedPort == port.port }
    }

    /// 一覧描画用に、ポート ID → 持ち主の対応表を作る。
    static func owners(of ports: [PortInfo], in runningApps: [RunningApp]) -> [UUID: RunningApp] {
        guard !runningApps.isEmpty else { return [:] }

        var result: [UUID: RunningApp] = [:]
        for port in ports {
            result[port.id] = owner(of: port, in: runningApps)
        }
        return result
    }

    /// `http://localhost:3000` のような文字列からポート番号を取り出す。
    static func port(fromURLString urlString: String?) -> Int? {
        guard let urlString, let components = URLComponents(string: urlString) else { return nil }
        if let port = components.port { return port }

        // ポートが省略された URL は既定のポートとして扱う。
        switch components.scheme?.lowercased() {
        case "http": return 80
        case "https": return 443
        default: return nil
        }
    }
}
