import Foundation
import os

/// root で動き、/etc/hosts の AppPlanter 区画だけを書き換える。
///
/// 受け取るのはエントリの一覧とハッシュだけ。書き込み先、区画の組み立て、検証はすべて
/// ヘルパー側で決める。依頼はシリアルキューで 1 件ずつ処理する。
final class HostsHelperService: NSObject, HostsHelperProtocol, @unchecked Sendable {

    /// 接続してきたユーザーが管理者か。接続を受け付けたときに一度だけ決める。
    private let callerIsAdministrator: Bool
    private let callerUID: uid_t

    init(callerUID: uid_t) {
        self.callerUID = callerUID
        self.callerIsAdministrator = HostsHelperPolicy.isAdministrator(uid: callerUID)
    }

    /// /etc は /private/etc へのシンボリックリンク。実体を直接扱う。
    static let hostsPath = "/private/etc/hosts"

    /// 書き込みのキュー。終了の判定もここで行うので、書き込みの途中で終了することはない。
    static let queue = DispatchQueue(label: "com.elephantnode.AppPlanter.HostsHelper.write")
    private static let logger = Logger(subsystem: HostsHelperConstants.label, category: "hosts")

    func apply(entriesJSON: Data, expectedDigest: String, reply: @escaping (Int) -> Void) {
        let isAdministrator = callerIsAdministrator
        let uid = callerUID
        // XPC の返事のブロックは、どのスレッドから呼んでもよい。
        nonisolated(unsafe) let reply = reply
        Self.queue.async {
            do throws(HostsUpdateError) {
                try Self.applySerially(
                    entriesJSON: entriesJSON, expectedDigest: expectedDigest, path: Self.hostsPath,
                    callerIsAdministrator: isAdministrator
                )
                Self.logger.info("applied for uid \(uid, privacy: .public) (administrator: \(isAdministrator, privacy: .public))")
                reply(0)
            } catch {
                Self.logger.error("apply failed for uid \(uid, privacy: .public): \(String(describing: error), privacy: .public)")
                reply(error.rawValue)
            }
        }
    }

    func protocolVersion(reply: @escaping (Int) -> Void) {
        reply(HostsHelperConstants.protocolVersion)
    }

    // MARK: - 書き込み

    /// `path` は常に `hostsPath`。引数にしているのは、一時ファイルで書き込み手順を確かめるためだけ。
    static func applySerially(
        entriesJSON: Data, expectedDigest: String, path: String, callerIsAdministrator: Bool
    ) throws(HostsUpdateError) {
        guard entriesJSON.count <= HostsHelperConstants.maxRequestBytes,
              let entries = try? JSONDecoder().decode([HostsEntry].self, from: entriesJSON) else {
            throw .invalidEntry
        }
        // 標準ユーザーには、開発用の名前をこの Mac と手元のネットワークに向けることだけを許す（アプリ側の確認は信用しない）。
        if let violation = HostsHelperPolicy.violation(entries, callerIsAdministrator: callerIsAdministrator) {
            throw violation
        }

        let current: Data
        do {
            current = try Data(contentsOf: URL(fileURLWithPath: path))
        } catch {
            throw .unreadable
        }

        // ハッシュの照合と全件の再検証はここで行う（アプリ側の検証は信用しない）。
        let updated = try HostsFileUpdater.updatedContents(of: current, expectedDigest: expectedDigest, entries: entries)
        guard updated != current else { return }

        try replaceAtomically(path, with: updated)
        logger.info("updated hosts managed block (\(entries.count) entries)")
        if path == hostsPath { flushDNSCache() }
    }

    /// 同じディレクトリの一時ファイルに書いてから rename する。読み手が書きかけの hosts を見ることはない。
    ///
    /// 所有者・パーミッションは元のファイルに揃える。シンボリックリンクや変更不可フラグの付いた
    /// hosts は、利用者が意図して管理しているものとみなし、置き換えずに失敗させる。
    private static func replaceAtomically(_ path: String, with data: Data) throws(HostsUpdateError) {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw .unreadable }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            logger.error("hosts is not a regular file; refusing to replace it")
            throw .writeFailed
        }
        let immutableFlags = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND)
        guard info.st_flags & immutableFlags == 0 else {
            logger.error("hosts has immutable/append-only flags; refusing to replace it")
            throw .writeFailed
        }

        let directory = (path as NSString).deletingLastPathComponent
        var template = Array("\(directory)/.hosts.appplanter.XXXXXX".utf8CString)
        let descriptor = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard descriptor >= 0 else { throw .writeFailed }
        let temporaryPath = template.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }

        var succeeded = false
        defer {
            if !succeeded { unlink(temporaryPath) }
        }

        let written = data.withUnsafeBytes { buffer -> Bool in
            var offset = 0
            while offset < buffer.count {
                let result = write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                if result < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += result
            }
            return true
        }
        let finished = written
            && fchmod(descriptor, info.st_mode & 0o7777) == 0
            && fchown(descriptor, info.st_uid, info.st_gid) == 0
            && fsync(descriptor) == 0
        close(descriptor)
        guard finished else { throw .writeFailed }

        guard rename(temporaryPath, path) == 0 else { throw .writeFailed }
        succeeded = true
    }

    /// 名前解決のキャッシュを捨てる。固定のコマンドと引数だけを使う。
    private static func flushDNSCache() {
        run("/usr/bin/dscacheutil", ["-flushcache"])
        run("/usr/bin/killall", ["-HUP", "mDNSResponder"])
    }

    private static func run(_ path: String, _ arguments: [String]) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            logger.error("failed to run \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
