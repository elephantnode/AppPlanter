import Foundation

/// AppPlanter を同時に 1 つしか動かさないための判定。
///
/// 同じバンドル ID の AppPlanter が 2 つ動くと、同じ UserDefaults と /etc/hosts を、それぞれが
/// 起動時に読んだ古い内容で書き戻す。登録アプリの追加が黙って消え、hosts は相手の書き込みを
/// 「食い違い」とみなして、すべて解除するまで書けなくなった。Xcode のビルドと /Applications の版を
/// 両方開いたとき、更新で古い版を終了し忘れたときに起きる。
///
/// 残すのは先に起動した方。後から開いた方が終了するので、誤って別のビルドを開いても、
/// 動いている開発サーバーは止まらない。
nonisolated enum SingleInstancePolicy {

    struct Instance: Equatable {
        let pid: pid_t
        /// プロセスの開始時刻。取れなければ nil（pid で比べる）。
        let startDate: Date?
    }

    /// `own` が譲るべき、先に起動した別の AppPlanter。無ければ nil（このまま動いてよい）。
    ///
    /// 先に起動した方だけを返すので、2 つがほぼ同時に起動しても、両方が終了することはない。
    static func instanceToDeferTo(own: Instance, others: [Instance]) -> Instance? {
        others
            .filter { $0.pid != own.pid && launchedEarlier($0, than: own) }
            .min { launchedEarlier($0, than: $1) }
    }

    /// `a` が `b` より先に起動したか。開始時刻が同じか取れないときは、pid の小さい方を先とみなす。
    static func launchedEarlier(_ a: Instance, than b: Instance) -> Bool {
        if let aDate = a.startDate, let bDate = b.startDate, aDate != bDate {
            return aDate < bDate
        }
        return a.pid < b.pid
    }

    /// プロセスの開始時刻（`sysctl` の `p_starttime`）。
    ///
    /// `NSRunningApplication.launchDate` は LaunchServices を通さない起動（Xcode からの実行）では
    /// nil になるので使わない。
    static func startDate(of pid: pid_t) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        guard start.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
    }
}
