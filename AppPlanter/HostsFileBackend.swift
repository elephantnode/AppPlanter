import Foundation
import os

/// hosts ファイルの読み書き口。
///
/// 読み取りは一般ユーザーでもできるので直接読む。書き込みだけが権限を要する。
/// テストでは一時ファイルに書く実装を注入し、実機の /etc/hosts には触れない。
nonisolated protocol HostsFileBackend: Sendable {
    func read() throws -> Data
    /// 管理区画を `entries` に差し替える。空なら区画を取り除く。
    /// `expectedDigest` と現行ファイルが食い違えば `HostsUpdateError.externallyModified` を投げる。
    func apply(entries: [HostsEntry], expectedDigest: String) async throws(HostsUpdateError)
}

/// 実機の /etc/hosts。書き込みは権限ヘルパー（`AppPlanterHostsHelper`）に XPC で依頼する。
nonisolated struct PrivilegedHostsBackend: HostsFileBackend {
    static let hostsURL = URL(fileURLWithPath: "/etc/hosts")

    /// 応答が返らないまま待ち続けないための上限。ヘルパーの処理自体は数十ミリ秒で終わる。
    static let timeout: Duration = .seconds(15)

    private static let logger = Logger(subsystem: HostsHelperConstants.appBundleIdentifier, category: "hosts-helper")

    func read() throws -> Data {
        try Data(contentsOf: Self.hostsURL)
    }

    func apply(entries: [HostsEntry], expectedDigest: String) async throws(HostsUpdateError) {
        guard HostsHelperRegistration.status() == .enabled else { throw .helperUnavailable }
        // ヘルパーも同じ規則で断る。先に確かめて、理由の分かるエラーにする。
        guard HostsHelperPolicy.disallowedEntries(entries, callerIsAdministrator: HostsHelperPolicy.isAdministrator(uid: getuid())).isEmpty else {
            throw .addressNotAllowed
        }
        guard let payload = try? JSONEncoder().encode(entries) else { throw .invalidEntry }

        let code = await Self.send(payload: payload, expectedDigest: expectedDigest)
        guard code != 0 else { return }
        throw HostsUpdateError(rawValue: code) ?? .writeFailed
    }

    /// 動いているヘルパーの版。接続できない・応答が無い場合は nil。
    static func reportedProtocolVersion() async -> Int? {
        let value = await withHelper(failure: -1) { helper, reply in
            helper.protocolVersion { reply($0) }
        }
        return value < 0 ? nil : value
    }

    /// 結果コードを返す。接続できない・応答が無い場合は `helperUnavailable`。
    ///
    /// 同じ接続でまず版を確かめ、食い違えば書かない。古いヘルパーは約束事が違うかもしれない。
    private static func send(payload: Data, expectedDigest: String) async -> Int {
        await withHelper(failure: HostsUpdateError.helperUnavailable.rawValue) { helper, reply in
            helper.protocolVersion { version in
                guard HostsHelperCompatibility.check(reported: version) == .current else {
                    logger.error("helper reports protocol \(version), expected \(HostsHelperConstants.protocolVersion)")
                    reply(HostsUpdateError.helperOutdated.rawValue)
                    return
                }
                helper.apply(entriesJSON: payload, expectedDigest: expectedDigest) { reply($0) }
            }
        }
    }

    /// ヘルパーに 1 回だけ問い合わせる。接続の失敗とタイムアウトは `failure` を返す。
    private static func withHelper(
        failure: Int,
        _ body: @escaping (HostsHelperProtocol, @escaping (Int) -> Void) -> Void
    ) async -> Int {
        let connection = NSXPCConnection(machServiceName: HostsHelperConstants.machServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: HostsHelperProtocol.self)
        // 同名の Mach サービスを騙る別プロセスに依頼を渡さない。
        connection.setCodeSigningRequirement(HostsHelperConstants.helperRequirement)
        connection.resume()
        defer { connection.invalidate() }

        let once = ReplyOnce()
        return await withCheckedContinuation { continuation in
            once.install(continuation)

            let proxy = connection.remoteObjectProxyWithErrorHandler { error in
                logger.error("helper connection failed: \(error.localizedDescription, privacy: .public)")
                once.resume(failure)
            }
            guard let helper = proxy as? HostsHelperProtocol else {
                once.resume(failure)
                return
            }
            body(helper) { once.resume($0) }
            Task {
                try? await Task.sleep(for: timeout)
                once.resume(failure)
            }
        }
    }
}

/// 応答・エラー・タイムアウトのどれが先に来ても、continuation を一度だけ再開する。
private nonisolated final class ReplyOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Int, Never>?

    func install(_ continuation: CheckedContinuation<Int, Never>) {
        lock.withLock { self.continuation = continuation }
    }

    func resume(_ value: Int) {
        let pending = lock.withLock { () -> CheckedContinuation<Int, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}
