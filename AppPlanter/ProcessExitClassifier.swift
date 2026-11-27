import Foundation

/// プロセス終了を「ユーザーが止めた」か「クラッシュした」かに振り分ける。
///
/// Stop はプロセスグループに SIGTERM を送るが、SIGTERM を受けたプロセスが
/// 0 で終わるとは限らない（Next.js の `next start` は 143 = 128 + SIGTERM で終わる）。
/// そのため終了コードだけでは判定できず、AppPlanter 自身が停止を要求したかどうかを優先する。
/// 純粋なロジックなので nonisolated にして、テストから main actor なしで使えるようにする。
nonisolated enum ProcessExitClassifier {
    enum Outcome: Equatable {
        /// 停止を要求した、または 0 で正常終了した
        case stopped
        /// 停止を要求していないのに 0 以外で終了した
        case crashed(exitCode: Int32)
    }

    static func classify(exitCode: Int32, stopRequested: Bool) -> Outcome {
        if stopRequested || exitCode == 0 { return .stopped }
        return .crashed(exitCode: exitCode)
    }
}
