import Foundation
import Security

/// ソケットにつないできた相手が、同梱の appplanter-agent かを確かめる。
///
/// 同じユーザーのプロセスなら誰でもこのツールを実行できるので、ここは本当の境界ではない
/// （境界は設定のスイッチと、操作や依頼での人の確認。docs/AI_AGENTS.md）。それでも、ほかの
/// プログラムがソケットに直接話しかける道は閉じておく。ほかのユーザーのプロセスは、フォルダの
/// 権限（0700）とソケットの権限（0600）に加えて、ここでも断る。
nonisolated enum AgentPeerVerifier {

    /// 相手が同じユーザーで、`requirement` を満たすコード署名を持つか。
    static func verify(_ descriptor: Int32, requirement: String = AgentConstants.toolRequirement) -> Bool {
        guard isSameUser(descriptor), let token = auditToken(descriptor) else { return false }
        return satisfies(token, requirement: requirement)
    }

    static func isSameUser(_ descriptor: Int32) -> Bool {
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0,
              credentials.cr_version == XUCRED_VERSION else { return false }
        return credentials.cr_uid == getuid()
    }

    /// 相手のプロセスの監査トークン。pid と違い使い回されないので、署名の確認に使える。
    static func auditToken(_ descriptor: Int32) -> audit_token_t? {
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0 else { return nil }
        return token
    }

    static func satisfies(_ token: audit_token_t, requirement: String) -> Bool {
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess,
              let parsed else { return false }
        let tokenData = withUnsafeBytes(of: token) { Data($0) }
        let attributes = [kSecGuestAttributeAudit: tokenData] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], parsed) == errSecSuccess
    }
}
