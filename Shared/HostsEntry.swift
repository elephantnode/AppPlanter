import Foundation

/// hosts の 1 行分（1 アドレス・1 ホスト名）。
///
/// hosts ファイルは 1 行に複数のホスト名を書けるが、比較と衝突検出を単純にするため
/// 内部では常に 1 ホスト名ずつに分解して扱う。
nonisolated struct HostsEntry: Codable, Hashable {
    var address: String
    var hostname: String

    init(address: String, hostname: String) {
        self.address = address
        self.hostname = hostname
    }
}
