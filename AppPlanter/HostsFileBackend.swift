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
        guard let payload = try? JSONEncoder().encode(entries) else { throw .invalidEntry }

        let code = await Self.send(payload: payload, expectedDigest: expectedDigest)
        guard code != 0 else { return }
        throw HostsUpdateError(rawValue: code) ?? .writeFailed
    }

    /// 結果コードを返す。接続できない・応答が無い場合は `helperUnavailable`。
    private static func send(payload: Data, expectedDigest: String) async -> Int {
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
                once.resume(HostsUpdateError.helperUnavailable.rawValue)
            }
            guard let helper = proxy as? HostsHelperProtocol else {
                once.resume(HostsUpdateError.helperUnavailable.rawValue)
                return
            }
            helper.apply(entriesJSON: payload, expectedDigest: expectedDigest) { code in
                once.resume(code)
            }
            Task {
                try? await Task.sleep(for: timeout)
                once.resume(HostsUpdateError.helperUnavailable.rawValue)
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
