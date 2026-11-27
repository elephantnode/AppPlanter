import Foundation

/// アプリから開く外部リンクの一覧。
///
/// ソース・リリース・不具合報告はすべて公開リポジトリ 1 つにまとめる。
/// リンク先を変えるときはここだけを直す。
nonisolated enum AppLinks {
    /// 公開リポジトリ（ソース、README、リリースノート、.dmg）
    static let repository = URL(string: "https://github.com/elephantnode/AppPlanter")!

    /// `UpdateChecker` が参照する最新リリースの API。アプリが行う唯一の通信先
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/elephantnode/AppPlanter/releases/latest")!

    /// 不具合報告・要望の窓口
    static let feedback = URL(string: "https://github.com/elephantnode/AppPlanter/issues")!

    /// 開発の応援（GitHub Sponsors）。任意で、使える機能は変わらない
    static let support = URL(string: "https://github.com/sponsors/elephantnode")!
}
