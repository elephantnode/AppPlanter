import Foundation

/// エディタのアイコンを SF Symbols とプリセットの色で指定したもの。
///
/// `EditorApp.icon` が nil のときは標準の表示（アプリのアイコン、コマンド専用ならターミナルの記号）。
/// Optional のフィールドなので、古いデータやバックアップはそのまま読める。
nonisolated struct EditorIcon: Codable, Hashable {
    var symbolName: String
    var color: EditorIconColor

    init(symbolName: String, color: EditorIconColor) {
        self.symbolName = symbolName
        self.color = color
    }

    enum CodingKeys: String, CodingKey {
        case symbolName
        case color
    }

    // 将来の色を古い版で読んでも、エディタの登録全体を壊さず灰色として扱う。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbolName = try container.decodeIfPresent(String.self, forKey: .symbolName) ?? EditorIconCatalog.defaultSymbol
        let rawColor = try container.decodeIfPresent(String.self, forKey: .color)
        color = rawColor.flatMap(EditorIconColor.init(rawValue:)) ?? .gray
    }
}

/// 選べる色。システムカラーに対応させ、ダークモードでの見え方は OS に任せる。
nonisolated enum EditorIconColor: String, Codable, CaseIterable, Identifiable {
    case blue, purple, pink, red, orange, yellow, green, mint, cyan, indigo, brown, gray

    var id: String { rawValue }
}

/// アイコン選択の一覧。SF Symbols には一覧を取る公開 API が無いので、開発向けの記号を厳選して並べる。
/// 一覧に無い記号は名前で直接指定できる。
nonisolated enum EditorIconCatalog {
    static let defaultSymbol = "chevron.left.forwardslash.chevron.right"

    static let symbols: [String] = [
        "chevron.left.forwardslash.chevron.right", "curlybraces", "terminal", "terminal.fill",
        "apple.terminal", "command", "keyboard", "text.cursor", "function", "swift",
        "hammer", "hammer.fill", "wrench.and.screwdriver", "gearshape", "gearshape.2", "cpu",
        "server.rack", "externaldrive", "cylinder.split.1x2", "network", "globe", "cloud",
        "bolt", "bolt.fill", "flame", "leaf", "sparkles", "wand.and.stars", "brain", "atom",
        "paintbrush", "paintbrush.pointed", "pencil", "pencil.and.outline", "doc.text", "book",
        "books.vertical", "folder", "shippingbox", "cube", "square.stack.3d.up", "puzzlepiece",
        "ant", "ladybug", "testtube.2", "chart.bar", "bubble.left.and.bubble.right", "magnifyingglass",
        "eye", "star", "heart", "macwindow", "laptopcomputer", "play.fill",
    ]

    /// 入力された記号名の前後の空白を落とす。
    static func normalizedSymbolName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
