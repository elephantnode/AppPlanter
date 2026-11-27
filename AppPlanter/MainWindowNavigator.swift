import Foundation
import Combine

/// メイン画面の外（メニューバー、⌘, など）から、表示するタブを指定するための受け渡し口。
///
/// メイン画面がまだ無いときに指定しても取りこぼさないよう、要求を値として持ち、
/// `ContentView` が表示時に受け取ってから消す。
@MainActor
final class MainWindowNavigator: ObservableObject {
    static let shared = MainWindowNavigator()

    @Published var requestedTab: MainTab?
    /// 設定タブを開くときの区分。nil なら最後に見ていた区分のままにする。
    private(set) var requestedSettingsPane: SettingsPane?

    /// 設定タブを表示する。メイン画面が閉じているときは、呼び出し側でウィンドウも開く。
    func showSettings(_ pane: SettingsPane? = nil) {
        requestedSettingsPane = pane
        requestedTab = .settings
    }

    /// 届いている要求を取り出して消す。
    func takeSettingsPane() -> SettingsPane? {
        defer { requestedSettingsPane = nil }
        return requestedSettingsPane
    }
}
