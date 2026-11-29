import Foundation

/// 更新の確認をいつ行うか、取ってきた版が新しいか。`UpdateChecker` から切り出した純粋関数。
///
/// 入れ替えは利用者が DMG で行う。ここは「知らせる」ための判断だけを持つ。
nonisolated enum UpdateCheckPolicy {
    /// 自動で確認する間隔。メニューバーに常駐して何日も動き続けるので、起動時だけでなく
    /// 定期的に `isDue` を見て、この間隔を過ぎていれば確認する。
    static let interval: TimeInterval = 24 * 60 * 60

    /// 確認してよいか。前回の成功から `interval` が過ぎていれば確認する。
    /// 時計が戻って前回が未来になっている場合も、確認し直す（いつまでも確認しなくなるのを防ぐ）。
    static func isDue(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed >= interval || elapsed < 0
    }

    /// リリースのタグ（`v1.0.1` など）を版の文字列にする。
    static func version(fromTag tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
    }

    /// `latest` が `current` より新しいか。`1.10.0` と `1.9.0` のように数として比べる。
    static func isNewer(_ latest: String, than current: String) -> Bool {
        !latest.isEmpty && latest.compare(current, options: .numeric) == .orderedDescending
    }

    /// 知らせるリリースのページ。GitHub の https のページだけを開く。
    static func releasePage(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "github.com" else { return nil }
        return url
    }
}
