import Foundation

nonisolated struct DevApp: Identifiable, Hashable, Codable {
    let id: UUID
    var name: String
    var workingDirectory: String
    var shellCommand: String
    var localURL: String?
    /// 所属グループ。nil は未分類。
    ///
    /// Optional であることが後方互換の要。合成 Codable は Optional を
    /// decodeIfPresent / encodeIfPresent で扱うため、このフィールドを持たない
    /// 既存の registeredDevApps や古いバックアップもそのまま読める。
    /// 非 Optional にすると既存の登録データが丸ごとデコードできなくなる。
    var groupID: UUID?
    /// メニューバーの一覧に出すか。false でも登録自体は残り、Apps タブからは操作できる。
    ///
    /// 非 Optional なので合成 Codable のままでは既存データを読めない（下の
    /// init(from:) を参照）。呼び出し側では常に値がある方が扱いやすいため、
    /// Optional にはせず手書きデコードで既定値を埋める。
    var showsInMenuBar: Bool
    /// アイコンの色。nil は自動。
    var color: ItemColor?

    init(
        id: UUID = UUID(),
        name: String,
        workingDirectory: String,
        shellCommand: String,
        localURL: String? = nil,
        groupID: UUID? = nil,
        showsInMenuBar: Bool = true,
        color: ItemColor? = nil
    ) {
        self.id = id
        self.name = name
        self.workingDirectory = workingDirectory
        self.shellCommand = shellCommand
        self.localURL = localURL
        self.groupID = groupID
        self.showsInMenuBar = showsInMenuBar
        self.color = color
    }

    // MARK: - Codable

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case workingDirectory
        case shellCommand
        case localURL
        case groupID
        case showsInMenuBar
        case color
    }

    // encode(to:) は CodingKeys が全プロパティを覆うので合成に任せる。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        workingDirectory = try container.decode(String.self, forKey: .workingDirectory)
        shellCommand = try container.decode(String.self, forKey: .shellCommand)
        localURL = try container.decodeIfPresent(String.self, forKey: .localURL)
        groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
        // このキーを持たない既存データは「表示する」として読む。ここを decode に
        // すると keyNotFound で配列全体が落ち、登録済みアプリが消える。
        showsInMenuBar = try container.decodeIfPresent(Bool.self, forKey: .showsInMenuBar) ?? true
        color = ItemColor.decodeIfPresent(from: container, forKey: .color)
    }
}
