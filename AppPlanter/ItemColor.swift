import Foundation

/// グループとアプリに付ける色。選んでいない（nil）ときは自動で決まる（`QuickSwitcherAppearance`）。
nonisolated enum ItemColor: String, Codable, CaseIterable, Identifiable {
    case teal, blue, indigo, purple, pink, red, orange, green, gray

    /// 上から下へのグラデーション。どちらの端も、上に載せる白い文字が読める濃さにする（ThemePaletteTests）。
    struct Hue: Hashable {
        let top: UInt32
        let bottom: UInt32
    }

    var id: String { rawValue }

    var hue: Hue {
        switch self {
        case .teal: Hue(top: 0x1597A5, bottom: 0x0B6780)
        case .blue: Hue(top: 0x3E8EEB, bottom: 0x2363C9)
        case .indigo: Hue(top: 0x7077E8, bottom: 0x4A4FC4)
        case .purple: Hue(top: 0x9A68DE, bottom: 0x7040B8)
        case .pink: Hue(top: 0xDB5C95, bottom: 0xB23A74)
        case .red: Hue(top: 0xE0674F, bottom: 0xBC4530)
        case .orange: Hue(top: 0xBF7818, bottom: 0x96590C)
        case .green: Hue(top: 0x3A9A5B, bottom: 0x22743F)
        case .gray: Hue(top: 0x7C8A98, bottom: 0x586674)
        }
    }

    /// 自動の色に使う並び。グレーは「未分類」に使うので含めない。
    static let automatic: [ItemColor] = allCases.filter { $0 != .gray }

    /// 保存データから読む。色が読めなくても、アプリやグループの登録は失わない。
    static func decodeIfPresent<Key>(from container: KeyedDecodingContainer<Key>, forKey key: Key) -> ItemColor? {
        guard let raw = try? container.decodeIfPresent(String.self, forKey: key) else { return nil }
        return ItemColor(rawValue: raw)
    }
}
