import Foundation

/// /etc/hosts に書く前に、利用者に行そのものを見せて確かめるもの（Claude Security の F8）。
///
/// 設定（UserDefaults の `hostsConfiguration`）は、同じ利用者のプロセスなら書き換えられる。
/// メニューバーの切り替えや「前回の状態に戻す」「再適用」は行の中身を見せないので、仕込まれた
/// `203.0.113.9 github.com` のような行が、ヘルパー（root）を通してパスワード無しに書かれうる。
/// そこで、実際に書く行で判定し、新しく書く行のうち開発用ではないものは書く前に見せる。
nonisolated enum HostsWriteReview {

    /// 確かめてもらう行。`entries` のうち、すでに管理区画にある行と、開発用の名前
    /// （`HostsHelperPolicy.isDevelopmentHostname`）をこの Mac か手元のネットワークに向ける行を除いたもの。
    /// 開発用の行は、管理者以外にも許している範囲で、実在の名前を乗っ取れないので確かめない。
    static func entriesNeedingConfirmation(_ entries: [HostsEntry], alreadyWritten: [HostsEntry]) -> [HostsEntry] {
        let written = Set(alreadyWritten.map(key))
        var seen = Set<String>()
        return entries.filter { entry in
            let id = key(entry)
            guard !written.contains(id), seen.insert(id).inserted else { return false }
            return !(HostsHelperPolicy.isDevelopmentHostname(entry.hostname) && HostsHelperPolicy.isLocalAddress(entry.address))
        }
    }

    /// 確認の画面に並べる行。`entries` のすべてを、同じ順に 1 行ずつ。
    ///
    /// 先頭だけにして「ほか N 行」とすると、見せていない行まで書くことになる。
    /// 設定を書き換えられるプロセスは行の並びも決められるので、21 行目以降に本命を置けば、
    /// 利用者が見た行だけを確かめて「書き込む」を押した時点で通ってしまう。だから省かない。
    static func displayLines(_ entries: [HostsEntry]) -> [String] {
        entries.map { "\($0.address)  \($0.hostname)" }
    }

    private static func key(_ entry: HostsEntry) -> String {
        entry.address.trimmingCharacters(in: .whitespaces).lowercased() + " "
            + HostnameValidator.normalizedHostname(entry.hostname)
    }
}
