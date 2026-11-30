import Foundation

/// hosts の更新で起きうる失敗。XPC でも運べるよう整数の raw value を持つ。
nonisolated enum HostsUpdateError: Int, Error, Equatable {
    /// 読んだ時点からファイルが変わっている。他のツールや手作業の変更を上書きしない。
    case externallyModified = 1
    case brokenMarkers = 2
    /// 不正なホスト名・アドレス、または件数の上限超え。
    case invalidEntry = 3
    /// UTF-8 として読めない。
    case unreadable = 4
    case writeFailed = 5
    /// 権限ヘルパーが未登録・未承認、または接続できない。
    case helperUnavailable = 6
    /// 動いているヘルパーが、このアプリと違う版。何も書かずに入れ替えを案内する（アプリ側だけで使う）。
    case helperOutdated = 7
    /// 標準ユーザーの依頼に、この Mac と手元のネットワーク以外のアドレスが含まれる（`HostsHelperPolicy`）。
    case addressNotAllowed = 8
    /// 標準ユーザーの依頼に、開発用に予約された名前（`.test` など）以外の名前が含まれる（`HostsHelperPolicy`）。
    case hostnameNotAllowed = 9
}

/// 管理区画の差し替え。権限ヘルパーとテスト用のバックエンドで同じ手順を使う。
///
/// ここは書き込み直前の最後の関門なので、呼び出し元の検証を信用せず全件を検証し直す。
nonisolated enum HostsFileUpdater {

    /// 管理区画に書ける行数の上限。ヘルパーへ巨大な入力を送り込まれた場合の歯止め。
    static let maxEntries = 2000

    /// - Parameter expectedDigest: 呼び出し元が判断に使ったファイル内容のハッシュ。
    static func updatedContents(
        of current: Data,
        expectedDigest: String,
        entries: [HostsEntry]
    ) throws(HostsUpdateError) -> Data {
        guard HostsFileDocument.digest(of: current) == expectedDigest else { throw .externallyModified }
        guard let text = String(data: current, encoding: .utf8) else { throw .unreadable }
        guard entries.count <= maxEntries else { throw .invalidEntry }

        var normalized: [HostsEntry] = []
        normalized.reserveCapacity(entries.count)
        for entry in entries {
            guard let valid = HostnameValidator.normalizedEntry(entry) else { throw .invalidEntry }
            normalized.append(valid)
        }

        do {
            return Data(try HostsFileDocument.replacingManagedBlock(in: text, with: normalized).utf8)
        } catch {
            throw .brokenMarkers
        }
    }
}
