import SwiftUI
import AppKit

/// 表示中のログと新しいログの差。表示は、足すだけで済むならそうし、全文の置き換えを避ける。
nonisolated enum LogTextUpdate: Equatable {
    case unchanged
    /// 前の内容はそのままで、末尾にこれを足す。
    case append(String)
    /// 先頭が変わった（古い行を捨てた、消した、別のアプリに切り替えた）。全文を置き換える。
    case replace

    static func between(_ shown: String, _ new: String) -> LogTextUpdate {
        if shown == new { return .unchanged }
        guard !shown.isEmpty, new.utf8.starts(with: shown.utf8) else { return .replace }
        let start = new.utf8.index(new.utf8.startIndex, offsetBy: shown.utf8.count)
        return .append(String(Substring(new.utf8[start...])))
    }
}

/// ログの表示。
///
/// 以前は SwiftUI の `Text` 1 つで最大 200 KB（1 万行以上）を描いていた。`Text` は見えていない行まで
/// 配置して描画用の層を持つので、出力が多いアプリでは、止めた後も約 300 MB が残っていた。
/// `NSTextView`（TextKit 2）は見えている範囲だけを配置し、届いた分は末尾に足すだけで済む。
struct LogTextView: NSViewRepresentable {
    let text: String
    /// 選んでいるアプリ。切り替えたら末尾へ移る。
    let appID: UUID?

    final class Coordinator {
        var shown = ""
        var appID: UUID?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        // ログの面はライト・ダークどちらでも暗い。
        scrollView.scrollerKnobStyle = .light
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = false
            textView.allowsUndo = false
            textView.drawsBackground = false
            textView.usesFindBar = true
            textView.isIncrementalSearchingEnabled = true
            textView.textContainerInset = NSSize(width: Theme.Space.md, height: Theme.Space.md)
            textView.typingAttributes = Self.attributes
            textView.setAccessibilityLabel(String(localized: "Logs"))
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView,
              let storage = textView.textStorage else { return }
        let coordinator = context.coordinator
        let switchedApp = coordinator.appID != appID
        let update = switchedApp ? .replace : LogTextUpdate.between(coordinator.shown, text)
        guard update != .unchanged else { return }

        // 末尾を見ているときだけ、新しい行についていく。上へ戻って読んでいる間は動かさない。
        let follows = switchedApp || isScrolledToBottom(scrollView)
        switch update {
        case .unchanged:
            return
        case .append(let suffix):
            storage.append(NSAttributedString(string: suffix, attributes: Self.attributes))
        case .replace:
            storage.setAttributedString(NSAttributedString(string: text, attributes: Self.attributes))
        }
        coordinator.shown = text
        coordinator.appID = appID
        if follows { textView.scrollToEndOfDocument(nil) }
    }

    private func isScrolledToBottom(_ scrollView: NSScrollView) -> Bool {
        guard let documentView = scrollView.documentView else { return true }
        let visible = scrollView.contentView.bounds
        return visible.maxY >= documentView.frame.height - 24
    }

    private static let attributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        return [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: Theme.nsColor(ThemePalette.consoleText),
            .paragraphStyle: paragraph,
        ]
    }()
}
