import Foundation
import Combine

/// 実行中のアプリの出力（画面に出す分）。
///
/// `ProcessManager` から分けてある。ログは数ミリ秒おきに届くので、実行状態と同じ
/// `ObservableObject` に置くと、届くたびにアプリ全体・メニューバー・Apps タブまで描き直される。
/// ここは Logs タブだけが見る。届いた分は溜めておき、`flushInterval` ごとにまとめて反映する。
/// ファイルへの書き込みは `ProcessManager` の担当で、ここは表示だけを持つ。
@MainActor
final class LogStore: ObservableObject {
    @Published private(set) var textsByAppID: [UUID: String] = [:]
    /// 反映のたびに増える。末尾へのスクロールの合図に使う（200 KB の文字列同士を比べないため）。
    @Published private(set) var revision = 0

    private var pending: [UUID: String] = [:]
    private var flushTask: Task<Void, Never>?
    private let flushInterval: Duration

    init(flushInterval: Duration = .milliseconds(100)) {
        self.flushInterval = flushInterval
    }

    func text(for appID: UUID?) -> String {
        guard let appID else { return "" }
        return textsByAppID[appID] ?? ""
    }

    /// 溜めておき、次の反映で画面に出す。
    func append(_ text: String, for appID: UUID) {
        guard !text.isEmpty else { return }
        pending[appID, default: ""] += text
        scheduleFlush()
    }

    /// 溜めている分も含めて、すぐに消す。
    func clear(_ appID: UUID) {
        pending[appID] = nil
        textsByAppID[appID] = ""
        revision += 1
    }

    /// 溜めている分をすぐに反映する。
    func flush() {
        flushTask?.cancel()
        flushTask = nil
        guard !pending.isEmpty else { return }
        var texts = textsByAppID
        for (appID, text) in pending {
            texts[appID] = ProcessLogService.append(text, to: texts[appID] ?? "")
        }
        pending = [:]
        textsByAppID = texts
        revision += 1
    }

    /// プレビュー用に、内容をそのまま置き換える。
    func replace(_ text: String, for appID: UUID) {
        pending[appID] = nil
        textsByAppID[appID] = text
        revision += 1
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        let interval = flushInterval
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }
}
