import Foundation

/// エージェントからの要求を受けてよいか。設定 > AI エージェントのスイッチと、利用規約の同意で決まる。
///
/// 第 1 段階は読み取りだけなので、判定は「アクセス全体」と「ログ」の 2 つのスイッチで足りる。
/// 操作（起動・停止）や依頼（登録など）を足すときは、ここに段階を足す（docs/AI_AGENTS.md）。
nonisolated enum AgentPermissionPolicy {

    static func check(
        method: AgentMethod,
        accessEnabled: Bool,
        logAccessEnabled: Bool,
        termsAccepted: Bool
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
        return nil
    }
}
