import Foundation

/// 登録アプリに付けたローカルドメイン。
///
/// 向き先はループバック固定（`loopbackAddresses`）。任意の IP に向けたい用途は
/// プロファイルで扱い、こちらは「アプリにドメインを付けて ON/OFF する」だけに絞る。
/// 所属は `appID` で表し、`DevApp` 側には何も持たせない — `DevApp` に非 Optional の
/// フィールドを足すと手書きデコーダが必要になり、登録データ全体を巻き込むため。
nonisolated struct AppDomainBinding: Codable, Hashable, Identifiable {
    /// IPv4 と IPv6 の両方に書く。片方だけだと、::1 を先に引く環境で解決が遅れる。
    static let loopbackAddresses = ["127.0.0.1", "::1"]

    let appID: UUID
    var hostnames: [String]
    /// 利用者が望む状態。実際に反映済みかどうかは hosts ファイルを読んで判定する。
    var isEnabled: Bool
    /// HTTPS でも開けるようにするか。ドメイン自体が OFF の間は効かない。hosts の内容には影響しない。
    var usesHTTPS: Bool

    var id: UUID { appID }

    init(appID: UUID, hostnames: [String], isEnabled: Bool = false, usesHTTPS: Bool = false) {
        self.appID = appID
        self.hostnames = hostnames
        self.isEnabled = isEnabled
        self.usesHTTPS = usesHTTPS
    }

    var entries: [HostsEntry] {
        hostnames.flatMap { hostname in
            Self.loopbackAddresses.map { HostsEntry(address: $0, hostname: hostname) }
        }
    }

    enum CodingKeys: String, CodingKey {
        case appID
        case hostnames
        case isEnabled
        case usesHTTPS
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appID = try container.decode(UUID.self, forKey: .appID)
        hostnames = try container.decodeIfPresent([String].self, forKey: .hostnames) ?? []
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        usesHTTPS = try container.decodeIfPresent(Bool.self, forKey: .usesHTTPS) ?? false
    }
}

/// 止めている機能のスイッチ。
nonisolated enum HostsFeatures {
    /// 「一つだけ有効」（排他）のグループ。切り替えが分かりにくいので、今はどのグループも「複数を有効」として
    /// 動かし、モードを選ぶ画面も出さない。保存されたモードは書き換えないので、true に戻せば元の設定で動く。
    /// 排他のテストは、これが false の間はスキップされる。
    static let exclusiveGroups = false
}

/// グループ内のプロファイルの切り替え方。
nonisolated enum HostsGroupMode: String, Codable, CaseIterable {
    /// 一つだけ有効（全てオフも可）。
    case exclusive
    /// 複数を同時に有効にできる。
    case multiple
}

nonisolated struct HostsGroup: Codable, Hashable, Identifiable {
    let id: UUID
    var name: String
    var mode: HostsGroupMode

    init(id: UUID = UUID(), name: String, mode: HostsGroupMode = .multiple) {
        self.id = id
        self.name = name
        self.mode = mode
    }

    /// 実際の切り替え方。動きと表示はこちらを見る。`mode` は保存された値で、
    /// `HostsFeatures.exclusiveGroups` が false の間は排他でも「複数」として扱う。
    var effectiveMode: HostsGroupMode {
        HostsFeatures.exclusiveGroups ? mode : .multiple
    }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case mode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        // 将来のモードを古い版で読んでも、設定全体を壊さず「複数」として扱う。
        let rawMode = try container.decodeIfPresent(String.self, forKey: .mode)
        mode = rawMode.flatMap(HostsGroupMode.init(rawValue:)) ?? .multiple
    }
}

nonisolated struct HostsProfile: Codable, Hashable, Identifiable {
    let id: UUID
    var groupID: UUID
    var name: String
    var entries: [HostsEntry]
    var isEnabled: Bool

    init(id: UUID = UUID(), groupID: UUID, name: String, entries: [HostsEntry] = [], isEnabled: Bool = false) {
        self.id = id
        self.groupID = groupID
        self.name = name
        self.entries = entries
        self.isEnabled = isEnabled
    }

    enum CodingKeys: String, CodingKey {
        case id
        case groupID
        case name
        case entries
        case isEnabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        groupID = try container.decode(UUID.self, forKey: .groupID)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        entries = try container.decodeIfPresent([HostsEntry].self, forKey: .entries) ?? []
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
    }
}

/// 「すべて解除」の直前に ON だった項目。「前回の状態に戻す」で使う。
///
/// id だけを持つ。戻すときに既に削除されている項目は飛ばす。
nonisolated struct HostsEnabledSnapshot: Codable, Hashable {
    var appIDs: [UUID]
    var profileIDs: [UUID]

    init(appIDs: [UUID] = [], profileIDs: [UUID] = []) {
        self.appIDs = appIDs
        self.profileIDs = profileIDs
    }

    var isEmpty: Bool { appIDs.isEmpty && profileIDs.isEmpty }

    enum CodingKeys: String, CodingKey {
        case appIDs
        case profileIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appIDs = try container.decodeIfPresent([UUID].self, forKey: .appIDs) ?? []
        profileIDs = try container.decodeIfPresent([UUID].self, forKey: .profileIDs) ?? []
    }
}

/// Hosts 管理の設定一式。UserDefaults の `hostsConfiguration` に JSON 1 本で保存する。
///
/// 登録アプリ（`registeredDevApps`）とは別キーにしてある。hosts 側の設定が壊れても
/// アプリの登録には波及させないため。
nonisolated struct HostsConfiguration: Codable, Equatable {
    var appDomains: [AppDomainBinding]
    var groups: [HostsGroup]
    var profiles: [HostsProfile]
    /// 「すべて解除」の直前の状態。何も ON でないときの解除では上書きしない。
    var lastEnabled: HostsEnabledSnapshot?

    static let empty = HostsConfiguration()

    init(
        appDomains: [AppDomainBinding] = [],
        groups: [HostsGroup] = [],
        profiles: [HostsProfile] = [],
        lastEnabled: HostsEnabledSnapshot? = nil
    ) {
        self.appDomains = appDomains
        self.groups = groups
        self.profiles = profiles
        self.lastEnabled = lastEnabled
    }

    enum CodingKeys: String, CodingKey {
        case appDomains
        case groups
        case profiles
        case lastEnabled
    }

    // 欠けたキーは空として読む。将来キーを足しても古いデータがそのまま読めるようにする。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appDomains = try container.decodeIfPresent([AppDomainBinding].self, forKey: .appDomains) ?? []
        groups = try container.decodeIfPresent([HostsGroup].self, forKey: .groups) ?? []
        profiles = try container.decodeIfPresent([HostsProfile].self, forKey: .profiles) ?? []
        lastEnabled = try container.decodeIfPresent(HostsEnabledSnapshot.self, forKey: .lastEnabled)
    }

    /// ON の項目が 1 つも無い。
    var isAllOff: Bool {
        !appDomains.contains(where: \.isEnabled) && !profiles.contains(where: \.isEnabled)
    }

    /// 「前回の状態に戻す」で ON にできる項目が残っている。すべて OFF のときだけ意味を持つ。
    var canRestoreLastEnabled: Bool {
        guard isAllOff, let snapshot = lastEnabled else { return false }
        return snapshot.appIDs.contains { appDomain(for: $0) != nil }
            || snapshot.profileIDs.contains { id in profiles.contains { $0.id == id } }
    }

    func profiles(in groupID: UUID) -> [HostsProfile] {
        profiles.filter { $0.groupID == groupID }
    }

    func appDomain(for appID: UUID) -> AppDomainBinding? {
        appDomains.first { $0.appID == appID }
    }
}
