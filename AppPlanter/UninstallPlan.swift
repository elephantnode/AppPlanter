import Foundation

/// 「AppPlanter が加えた変更をすべて元に戻す」の手順を、今の状態から決める。
///
/// AppPlanter は設定のほかに、この Mac へ次のものを加える。アプリを消しただけでは残る。
/// - /etc/hosts の管理区画（ヘルパーが無いと消せない）
/// - ローカル CA の鍵・証明書・信頼設定
/// - root で動くヘルパー（LaunchDaemon）の登録
/// - ログイン項目
/// - PATH 上にコピーした `plant`
///
/// 順序に意味がある。区画はヘルパーを通してしか消せないので、ヘルパーの登録解除より前に消す。
/// 区画が残っているのにヘルパーが使えないときは、何もしないで止める — ヘルパーだけ消えると、
/// 区画をアプリから消す手段が無くなるため。
///
/// 登録したアプリなどの設定と `~/.appplanter` は消さない。消すかどうかは利用者が決める。
nonisolated enum UninstallPlan {

    /// /etc/hosts の様子。
    enum HostsFile: Equatable {
        /// AppPlanter の区画が無い。
        case clean
        case hasBlock
        case broken(HostsFileDocument.BrokenReason)
        case unreadable
    }

    struct State: Equatable {
        var hostsFile: HostsFile
        /// 設定の上で ON の項目がある。区画が無くても OFF にそろえる。
        var hasEnabledHostsItems: Bool
        var helper: HostsHelperRegistration.Status
        /// 登録されたヘルパーが違う版か、応答しない（`HostsHelperCompatibility.needsUpdate`）。
        var helperNeedsUpdate = false
        var hasCertificate: Bool
        var launchAtLogin: Bool
        /// AppPlanter が入れたと確かめられた `plant`。
        var plant: URL?
        /// PATH 上にあるが、AppPlanter のものとは確かめられない `plant`。消さずに知らせる。
        var foreignPlant: URL?
    }

    enum Step: Hashable {
        /// 最初に設定を書き出す。後から読み込めば、同じ状態に戻せる。
        case backUpSettings
        /// すべての項目を OFF にし、管理区画を取り除く（「すべて解除」と同じ）。
        case turnOffHosts
        case removeCertificate
        case unregisterHelper
        case turnOffLaunchAtLogin
        case removePlant(URL)
    }

    /// 始められない理由。
    enum Blocker: Equatable {
        /// 区画が残っているのに、ヘルパーが使えない。
        case helperNeeded(HostsHelperRegistration.Status)
        /// 区画が残っているのに、登録されたヘルパーが違う版か応答しない。先に入れ替えてもらう。
        case helperNeedsUpdate
        case brokenHostsFile(HostsFileDocument.BrokenReason)
        case unreadableHostsFile
    }

    static func hostsFile(fileText: String?) -> HostsFile {
        guard let fileText else { return .unreadable }
        switch HostsFileDocument.blockState(in: fileText) {
        case .absent: return .clean
        case .present: return .hasBlock
        case .broken(let reason): return .broken(reason)
        }
    }

    static func blocker(for state: State) -> Blocker? {
        switch state.hostsFile {
        case .clean: return nil
        case .unreadable: return .unreadableHostsFile
        case .broken(let reason): return .brokenHostsFile(reason)
        case .hasBlock:
            guard state.helper == .enabled else { return .helperNeeded(state.helper) }
            return state.helperNeedsUpdate ? .helperNeedsUpdate : nil
        }
    }

    /// 元に戻すものが残っているときは、先頭がバックアップの手順の列。何も無ければ空。
    static func steps(for state: State) -> [Step] {
        var steps: [Step] = []
        if state.hostsFile == .hasBlock || state.hasEnabledHostsItems { steps.append(.turnOffHosts) }
        if state.hasCertificate { steps.append(.removeCertificate) }
        if state.helper == .enabled || state.helper == .requiresApproval { steps.append(.unregisterHelper) }
        if state.launchAtLogin { steps.append(.turnOffLaunchAtLogin) }
        if let plant = state.plant { steps.append(.removePlant(plant)) }
        return steps.isEmpty ? [] : [.backUpSettings] + steps
    }
}
