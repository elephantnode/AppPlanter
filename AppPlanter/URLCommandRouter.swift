import Foundation
import Combine

/// URL スキームで届いたコマンドを受け取り、UI が拾える形で保持する。
///
/// `AppDelegate` は SwiftUI のシーンより先に呼ばれうる（コールド起動）。
/// ここは値を `@Published` に置くだけなので、`ContentView` が後から現れても取りこぼさない。
@MainActor
final class URLCommandRouter: ObservableObject {
    /// `NSApplicationDelegateAdaptor` が作る AppDelegate からも、`@StateObject` からも
    /// 同じ実体を見る必要があるので shared にしている。
    static let shared = URLCommandRouter()

    /// 承認待ちの登録内容。ContentView がこれを見て確認シートを出す。
    @Published var pendingDraft: DevAppDraft?
    @Published var errorAlert: AppLaunchAlertInfo?

    func handle(_ urls: [URL]) {
        for url in urls {
            handle(url)
        }
    }

    func handle(_ url: URL) {
        // 確認シートが出ている間に来たものは捨てる。勝手に差し替えると、
        // ユーザーが今見ている内容と承認する内容がずれる。
        guard pendingDraft == nil else { return }

        do {
            switch try URLCommandParser.parse(url) {
            case .addApp(var draft):
                // コマンド未指定なら、GUI の「Browse...」と同じ推測を効かせる。
                if draft.shellCommand.isEmpty {
                    let directoryURL = URL(fileURLWithPath: draft.workingDirectory)
                    draft.shellCommand = ProjectCommandDetector.suggestedCommand(at: directoryURL) ?? ""
                }
                pendingDraft = draft
            }
        } catch {
            errorAlert = AppLaunchAlertInfo(
                title: String(localized: "Could not handle the command"),
                message: error.localizedDescription
            )
        }
    }

    /// 利用規約に未同意のときは登録要求を捨てる。規約ゲートを URL から迂回させない。
    func discardPendingDraft() {
        pendingDraft = nil
    }
}
