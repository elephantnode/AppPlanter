import Foundation

/// クイックスイッチャーの見た目を決める計算。画面に依存しないのでテストできる。
nonisolated enum QuickSwitcherAppearance {
    typealias Hue = ItemColor.Hue
    static let neutral = ItemColor.gray.hue

    /// 選んだ色。無ければ並び順で決める。8 個までは自動どうしの色が重ならない。
    static func groupHue(_ id: UUID, in groups: [AppGroup]) -> Hue {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return neutral }
        return (groups[index].color ?? ItemColor.automatic[index % ItemColor.automatic.count]).hue
    }

    /// 選んだ色。無ければ id から決める。
    static func appHue(_ app: DevApp) -> Hue {
        (app.color ?? automaticColor(for: app.id)).hue
    }

    /// 登録順が変わっても同じ色になるよう、id から決める（hashValue は起動ごとに変わるので使わない）。
    static func automaticColor(for id: UUID) -> ItemColor {
        let sum = withUnsafeBytes(of: id.uuid) { $0.reduce(0) { $0 + Int($1) } }
        return ItemColor.automatic[sum % ItemColor.automatic.count]
    }

    /// 名前の頭文字。英字は 2 語なら 2 文字、日本語などは 1 文字。
    static func monogram(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        guard let first = words.first, let initial = first.first else { return "?" }
        guard initial.isASCII else { return String(initial) }
        let second = words.dropFirst().first?.first ?? first.dropFirst().first(where: \.isUppercase)
        return (String(initial) + (second.flatMap { $0.isASCII ? String($0) : nil } ?? "")).uppercased()
    }

    /// 選択からの距離に応じたアイコンの大きさ。
    static func magnification(distance: Int) -> Double {
        switch distance {
        case 0: 1.2
        case 1: 1.04
        default: 0.94
        }
    }

    /// 登場の遅れ。候補が多くても最後まで待たせない。
    static func entranceDelay(index: Int, selected: Int) -> Double {
        Double(min(abs(index - selected), 6)) * 0.028
    }
}
