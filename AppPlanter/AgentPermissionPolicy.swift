import Foundation

/// エージェントからの要求を受けてよいか。設定 > AI エージェントのスイッチと、利用規約の同意、
/// クライアントへの許可、アプリの除外で決まる（段階は docs/AI_AGENTS.md）。
nonisolated enum AgentPermissionPolicy {

    /// 操作（段階 O）を、このクライアント名に許したか。名前は自己申告なので、境界ではなく段差。
    enum ClientApproval: Equatable {
        case approved
        /// 利用者が断った（AppPlanter を終了するまで覚えておく）。
        case denied
        /// まだ聞いていない。
        case unknown
    }

    /// 断る理由。nil なら受けてよい。
    ///
    /// 判定の順番：規約 → アクセス → ログ → 依頼のスイッチ → 起動・停止のスイッチ → アプリの除外 →
    /// クライアントの許可（依頼では、無視しているクライアント）。依頼は毎回利用者が確かめるので、
    /// クライアントごとの初回の許可は要らない。
    /// クライアントの許可を最後にするのは、ほかの理由で断る要求のために、利用者へ確認を出さないため。
    static func check(
        method: AgentMethod,
        accessEnabled: Bool,
        logAccessEnabled: Bool,
        termsAccepted: Bool,
        operateEnabled: Bool = false,
        appExcluded: Bool = false,
        clientApproval: ClientApproval = .unknown,
        requestsEnabled: Bool = false,
        clientIgnored: Bool = false
    ) -> AgentError? {
        guard termsAccepted else {
            return AgentError(.termsNotAccepted, "Accept the AppPlanter terms of use first.")
        }
        guard accessEnabled else {
            return AgentError(.accessDisabled, "AI agent access is off. Turn it on in AppPlanter: Settings > AI Agents.")
        }
        if method.readsLogs && !logAccessEnabled {
            return AgentError(.logAccessDisabled, "Reading logs is off. Turn it on in AppPlanter: Settings > AI Agents.")
        }
        if method.needsRequestsSwitch && !requestsEnabled {
            return AgentError(.requestsDisabled, "Requests from agents are off. Ask the user to turn on Accept requests from agents in AppPlanter: Settings > AI Agents, or to make the change themselves.")
        }
        if method.tier == .request {
            if appExcluded {
                return AgentError(.appExcluded, "The user does not let agents operate this app. Ask the user to do it in AppPlanter.")
            }
            if clientIgnored {
                return AgentError(.clientDenied, "The user chose to ignore requests from this agent until AppPlanter quits. Ask the user instead.")
            }
            return nil
        }
        guard method.tier == .operate else { return nil }

        guard operateEnabled else {
            return AgentError(.operateDisabled, "Starting and stopping apps is off. Ask the user to turn it on in AppPlanter: Settings > AI Agents.")
        }
        if appExcluded {
            return AgentError(.appExcluded, "The user does not let agents operate this app. Ask the user to do it in AppPlanter.")
        }
        switch clientApproval {
        case .approved:
            return nil
        case .denied:
            return AgentError(.clientDenied, "The user did not allow this agent to operate apps in AppPlanter. Ask the user instead.")
        case .unknown:
            return AgentError(.approvalRequired, "AppPlanter is asking the user to allow this agent to operate apps. Tell the user, and try again after they allow it.")
        }
    }
}
