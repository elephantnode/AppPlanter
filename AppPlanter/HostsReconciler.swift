import Foundation

/// 保存済みの設定（望む状態）と、実際の /etc/hosts の管理区画を突き合わせる。
///
/// 起動時と適用前に使う。不一致を見つけても自動では書き込まない —
/// 外部で hosts を編集した人の変更を、黙って上書きしないため。
nonisolated enum HostsReconciler {

    enum Status: Equatable {
        /// 区画の中身が望む状態と一致している（どちらも空の場合を含む）。
        case inSync
        /// 区画に無い行（missing）や、望んでいない行（unexpected）がある。
        case outOfSync(missing: [HostsEntry], unexpected: [HostsEntry])
        case brokenMarkers(HostsFileDocument.BrokenReason)
    }

    /// - Parameter desired: `HostsPlanBuilder.Plan.entries`。
    static func status(desired: [HostsEntry], fileText: String) -> Status {
        if case .broken(let reason) = HostsFileDocument.blockState(in: fileText) {
            return .brokenMarkers(reason)
        }
        let actual = HostsFileDocument.managedEntries(in: fileText) ?? []
        let actualSet = Set(actual)
        let desiredSet = Set(desired)

        let missing = desired.filter { !actualSet.contains($0) }
        let unexpected = actual.filter { !desiredSet.contains($0) }
        if missing.isEmpty && unexpected.isEmpty { return .inSync }
        return .outOfSync(missing: missing, unexpected: unexpected)
    }
}
