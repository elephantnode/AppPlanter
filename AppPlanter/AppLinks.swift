import Foundation

/// アプリから開く外部リンクの一覧。
///
/// ソース・リリース・不具合報告は公開リポジトリ 1 つにまとめ、紹介ページと開発元は elephantnode.com に置く。
/// リンク先を変えるときはここだけを直す。
nonisolated enum AppLinks {
    /// AppPlanter の紹介ページ（開発元のサイトの中）。About の「Website」とヘルプから開く
    static let website = URL(string: "https://elephantnode.com/app/appplanter/")!

    /// 開発元 elephantnode solutions のサイト。About の著作権表示とヘルプから開く
    static let developer = URL(string: "https://elephantnode.com/")!

    /// 公開リポジトリ（ソース、README、リリースノート、.dmg）
    static let repository = URL(string: "https://github.com/elephantnode/AppPlanter")!

    /// `UpdateChecker` が参照する最新リリースの API。アプリが行う唯一の通信先
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/elephantnode/AppPlanter/releases/latest")!

    /// 不具合報告・要望の窓口
    static let feedback = URL(string: "https://github.com/elephantnode/AppPlanter/issues")!

    /// 開発の応援（GitHub Sponsors）。任意で、使える機能は変わらない。日英共通の正式な URL。
    static let support = URL(string: "https://github.com/sponsors/elephantnode")!

    /// 言語ごとに別のページを用意したときだけ書く（キーは `en`、`ja` などの言語コード）。
    /// 書いていない言語は `support` を使う。
    static let supportByLanguage: [String: URL] = [:]

    /// 表示言語に合った応援のページ。About のボタン、メニュー、支援画面はすべてここを通す。
    static func support(forLanguage identifier: String, overrides: [String: URL] = supportByLanguage) -> URL {
        let code = Locale.Language(identifier: identifier).languageCode?.identifier ?? identifier
        return overrides[code] ?? support
    }

    /// 今の AppPlanter の表示言語（言語の設定は次の起動で反映されるので、起動中は変わらない）での応援のページ。
    static var currentSupport: URL {
        support(forLanguage: Bundle.main.preferredLocalizations.first ?? "en")
    }
}
