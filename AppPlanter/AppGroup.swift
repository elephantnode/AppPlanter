import Foundation

/// アプリの所属先リスト。1 アプリは最大 1 グループに属する（`DevApp.groupID`）。
///
/// かつては `appIDs` を持つ「横断的な一括起動セット」で、1 アプリが複数グループに
/// 所属できた。所属情報の単一の情報源は `DevApp.groupID` に移したため、こちらは
/// 移行のためだけに旧データを読む。
nonisolated struct AppGroup: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String

    /// 旧形式の所属情報。読み込みのみで、エンコードはしない。
    ///
    /// 二重の情報源を残すと、排除したはずの多対多が復活する。`AppListMigration`
    /// が `DevApp.groupID` へ移し終えたら空にする。
    var legacyAppIDs: [UUID]

    /// グループごとメニューバーに出すか。OFF にすると中のアプリは各アプリの
    /// `showsInMenuBar` に関係なく出ない。各アプリの設定は書き換えないので、ON に戻せば元どおり。
    var showsInMenuBar: Bool

    /// フォルダーの色。nil は自動。
    var color: ItemColor?

    init(id: UUID = UUID(), name: String, legacyAppIDs: [UUID] = [], showsInMenuBar: Bool = true, color: ItemColor? = nil) {
        self.id = id
        self.name = name
        self.legacyAppIDs = legacyAppIDs
        self.showsInMenuBar = showsInMenuBar
        self.color = color
    }

    // MARK: - Codable

    // JSON のキー名は "appIDs" のまま維持する。旧バージョンが書き出した
    // UserDefaults の値とバックアップファイルを読めなくしないため。
    enum CodingKeys: String, CodingKey {
        case id
        case name
        case legacyAppIDs = "appIDs"
        case showsInMenuBar
        case color
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        // 新形式では書き出さないキーなので、欠けていても正常。
        legacyAppIDs = try container.decodeIfPresent([UUID].self, forKey: .legacyAppIDs) ?? []
        // 後から足したキー。古いデータでは欠けているので「表示する」として読む。
        showsInMenuBar = try container.decodeIfPresent(Bool.self, forKey: .showsInMenuBar) ?? true
        color = ItemColor.decodeIfPresent(from: container, forKey: .color)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(showsInMenuBar, forKey: .showsInMenuBar)
        try container.encodeIfPresent(color, forKey: .color)
        // legacyAppIDs は意図的に書き出さない。
    }
}
