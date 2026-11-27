import Foundation

/// テスト専用の UserDefaults スイートを用意する。
///
/// `UserDefaults.standard` を直接使うと、テストターゲットがアプリ本体に
/// ホストされている（TEST_HOST）ため、テスト実行が開発者本人の登録済み
/// アプリ・エディタ設定を実際に消してしまう。
///
/// スイート名はテストクラスごとに固定する。UUID で毎回変えると
/// ~/Library/Preferences に plist が溜まり続けるため。
///
/// 重要: スイート名にアプリのバンドル ID（com.elephantnode.AppPlanter）を
/// 前置しないこと。バンドル ID を含む名前を使うと cfprefsd がホストアプリ本体の
/// ドメインと絡み、テストランナーが接続前にハングする。
enum TestDefaults {

    static func make(_ name: String) -> (suiteName: String, defaults: UserDefaults) {
        let suiteName = "AppPlanterTests.\(name)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fatalError("Could not create UserDefaults suite: \(suiteName)")
        }
        // 前回の実行が残したデータを持ち越さない
        defaults.removePersistentDomain(forName: suiteName)
        return (suiteName, defaults)
    }

    /// スイートの中身を空にする。
    ///
    /// なお ~/Library/Preferences/<suiteName>.plist というファイル自体は残る。
    /// cfprefsd がテストプロセス終了後に空の plist を書き戻すため、
    /// ここでファイルを消しても競合して復活する。中身が空であれば
    /// テスト間の汚染はないので、ファイルの存在は許容する。
    /// スイート名を固定しているので、増え続けることはない。
    static func tearDown(suiteName: String, defaults: UserDefaults) {
        defaults.removePersistentDomain(forName: suiteName)
        UserDefaults.standard.removeSuite(named: suiteName)
    }
}
