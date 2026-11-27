import Foundation

nonisolated struct EditorApp: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var appPath: String
    var shortLabel: String
    /// フォルダを開くためのシェルスクリプト。nil ならフォルダをそのままアプリに渡す。
    /// 詳細は `EditorOpenScript`。Optional なので古いデータもそのまま読める。
    var openScript: String?
    /// アイコンの指定。nil なら標準（アプリのアイコン）。Optional なので古いデータもそのまま読める。
    var icon: EditorIcon?

    init(
        id: UUID = UUID(),
        name: String,
        appPath: String,
        shortLabel: String,
        openScript: String? = nil,
        icon: EditorIcon? = nil
    ) {
        self.id = id
        self.name = name
        self.appPath = appPath
        self.shortLabel = shortLabel
        self.openScript = openScript
        self.icon = icon
    }

    /// .app を持たず、開くスクリプト（`cursor .` など）だけで開くエディタ。
    /// appPath を空にして表す。フィールドを増やさないので、古いデータの読み書きも変わらない。
    var isCommandOnly: Bool {
        appPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 空白だけのスクリプトは「設定なし」として扱う。
    var effectiveOpenScript: String? {
        guard let openScript,
              !openScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return openScript
    }
}
