import AppKit
import UniformTypeIdentifiers

/// 「1 つだけ選ぶ」ファイル選択パネルの共通処理。
///
/// 各画面で同じ設定（複数選択なし、フォルダかファイルのどちらか）を書いていたのをまとめた。
/// キャンセルされたときは nil を返す。
enum OpenPanel {
    /// フォルダを 1 つ選ばせる。新しいフォルダも作れる。
    static func chooseFolder(message: String, startingAt directory: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = message
        if let directory { panel.directoryURL = directory }
        return run(panel)
    }

    /// 指定した種類のファイルを 1 つ選ばせる。
    static func chooseFile(
        of types: [UTType],
        message: String? = nil,
        title: String? = nil,
        startingAt directory: URL? = nil
    ) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = types
        if let message { panel.message = message }
        if let title { panel.title = title }
        if let directory { panel.directoryURL = directory }
        return run(panel)
    }

    private static func run(_ panel: NSOpenPanel) -> URL? {
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}
