import Foundation

/// エクスポート／インポートで受け渡す設定一式。
///
/// 設定は UserDefaults にしかないため、バンドル ID の変更・サンドボックスの
/// 切り替え・テストの誤爆といった単一の事故で丸ごと失われる。このアーカイブは
/// その唯一のコピーをユーザーの手元に持ち出せるようにするためのもの。
nonisolated struct SettingsArchive: Codable, Equatable {

    /// 書き出し形式のバージョン。読み込み側はこれより新しいファイルを拒否する。
    ///
    /// 2: アプリの所属を `DevApp.groupID` に移し、`AppGroup` の `appIDs` を
    ///    書き出さなくなった。バージョンを上げているのは後者のため —
    ///    1.0.0 の合成デコーダは `appIDs` が無いと keyNotFound を投げ、正常な
    ///    ファイルに対して「破損しています」と表示してしまう。上げておけば
    ///    代わりに「AppPlanter を更新してください」と正しく案内される。
    ///    なお古いファイル（1）はこちらから読める（下の decode を参照）。
    static let currentSchemaVersion = 2

    var schemaVersion: Int
    var exportedAt: Date
    var appVersion: String
    var apps: [DevApp]
    var groups: [AppGroup]
    var editors: [EditorApp]
    var preferredTerminal: EditorApp?
    var preferences: Preferences
    /// Hosts 管理の設定。nil はこの項目を持たない古いファイル。
    ///
    /// Optional なので旧ビルドは未知のキーとして無視でき、schemaVersion は上げていない。
    /// 取り込むときは全項目を無効にする（`SettingsBackup.mergingHosts`）。
    var hosts: HostsConfiguration?

    /// 一般設定。
    ///
    /// 利用規約への同意状態（hasAcceptedTerms）は意図的に含めない。含めると
    /// ファイルを 1 つ読み込ませるだけで同意画面を迂回できてしまう。
    struct Preferences: Codable, Equatable {
        var showWindowAtLaunch: Bool
        var notifyOnCrash: Bool
        var notifyOnStart: Bool
        /// HTTPS の待ち受けポート。nil はこの項目を持たない古いファイル。CA の鍵と信頼は書き出さない。
        var httpsPort: Int?
        var quickSwitcher: QuickSwitcherConfiguration?
        /// 表示言語。nil はこの項目を持たない古いファイル（今の言語を変えない）。
        var language: AppLanguage?
        /// ログイン時に起動するか。UserDefaults ではなく macOS（`SMAppService`）が持つ状態なので、
        /// 書き出すときに読み取って入れる。置き換えの取り込みでだけ反映する。nil は古いファイル。
        var launchAtLogin: Bool?
        /// 更新を自動で確認するか。nil はこの項目を持たない古いファイル（今の設定を変えない）。
        var checkForUpdatesAutomatically: Bool?
        /// 不正な追加設定だけを除外し、他の登録は通常どおり読み込めるようにする。
        var quickSwitcherWasInvalid = false

        enum CodingKeys: String, CodingKey {
            case showWindowAtLaunch, notifyOnCrash, notifyOnStart, httpsPort, quickSwitcher, language, launchAtLogin, checkForUpdatesAutomatically
        }

        init(showWindowAtLaunch: Bool, notifyOnCrash: Bool, notifyOnStart: Bool, httpsPort: Int? = nil, quickSwitcher: QuickSwitcherConfiguration? = nil, language: AppLanguage? = nil, launchAtLogin: Bool? = nil, checkForUpdatesAutomatically: Bool? = nil) {
            self.checkForUpdatesAutomatically = checkForUpdatesAutomatically
            self.launchAtLogin = launchAtLogin
            self.language = language
            self.quickSwitcher = quickSwitcher
            self.httpsPort = httpsPort
            self.showWindowAtLaunch = showWindowAtLaunch
            self.notifyOnCrash = notifyOnCrash
            self.notifyOnStart = notifyOnStart
        }

        /// 欠けている項目はアプリの既定値で補う。古い版が書いたファイルも読めるようにする。
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            showWindowAtLaunch = try container.decodeIfPresent(Bool.self, forKey: .showWindowAtLaunch) ?? false
            notifyOnCrash = try container.decodeIfPresent(Bool.self, forKey: .notifyOnCrash) ?? true
            notifyOnStart = try container.decodeIfPresent(Bool.self, forKey: .notifyOnStart) ?? true
            httpsPort = try container.decodeIfPresent(Int.self, forKey: .httpsPort)
            launchAtLogin = try? container.decodeIfPresent(Bool.self, forKey: .launchAtLogin)
            checkForUpdatesAutomatically = try? container.decodeIfPresent(Bool.self, forKey: .checkForUpdatesAutomatically)
            // 新しい版の言語など、読めない値は無視する。
            language = (try? container.decodeIfPresent(String.self, forKey: .language)).flatMap(AppLanguage.init(rawValue:))
            do {
                quickSwitcher = try container.decodeIfPresent(QuickSwitcherConfiguration.self, forKey: .quickSwitcher)
                if quickSwitcher?.validationError != nil { quickSwitcher = nil; quickSwitcherWasInvalid = true }
            } catch {
                quickSwitcher = nil
                quickSwitcherWasInvalid = true
            }
        }
    }

    init(
        schemaVersion: Int = SettingsArchive.currentSchemaVersion,
        exportedAt: Date,
        appVersion: String,
        apps: [DevApp],
        groups: [AppGroup],
        editors: [EditorApp],
        preferredTerminal: EditorApp?,
        preferences: Preferences,
        hosts: HostsConfiguration? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.appVersion = appVersion
        self.apps = apps
        self.groups = groups
        self.editors = editors
        self.preferredTerminal = preferredTerminal
        self.preferences = preferences
        self.hosts = hosts
    }

    /// 配列が丸ごと欠けていても読み込みは通す。部分的に壊れたファイルでも
    /// 救えるものは救う方が、全部を捨てるより被害が小さい。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date(timeIntervalSince1970: 0)
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? ""
        apps = try container.decodeIfPresent([DevApp].self, forKey: .apps) ?? []
        groups = try container.decodeIfPresent([AppGroup].self, forKey: .groups) ?? []
        editors = try container.decodeIfPresent([EditorApp].self, forKey: .editors) ?? []
        preferredTerminal = try container.decodeIfPresent(EditorApp.self, forKey: .preferredTerminal)
        preferences = try container.decodeIfPresent(Preferences.self, forKey: .preferences)
            ?? Preferences(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true)
        hosts = try container.decodeIfPresent(HostsConfiguration.self, forKey: .hosts)
    }
}

/// 設定アーカイブの読み書きと、インポート結果の組み立て。
///
/// ストアや UI に依存しない純粋な処理だけを置く。ファイル選択と
/// ストアへの反映は `BackupSettingsTab` の担当。
nonisolated enum SettingsBackup {

    // MARK: - Errors

    enum ImportError: LocalizedError, Equatable {
        /// JSON ではない、あるいは AppPlanter のアーカイブではない
        case notABackupFile
        /// 未対応の新しい形式
        case unsupportedSchemaVersion(found: Int)
        /// アーカイブではあるが中身が壊れている
        case unreadableContents(String)

        var errorDescription: String? {
            switch self {
            case .notABackupFile:
                return String(localized: "This file is not an AppPlanter settings backup.")
            case .unsupportedSchemaVersion(let found):
                return String(
                    format: String(localized: "This backup uses format version %lld, which this version of AppPlanter cannot read. Update AppPlanter and try again."),
                    Int64(found)
                )
            case .unreadableContents(let detail):
                return String(
                    format: String(localized: "The backup file is damaged and could not be read.\n\n%@"),
                    detail
                )
            }
        }
    }

    // MARK: - Import model

    enum ImportMode: String, CaseIterable, Identifiable {
        /// 未登録のものだけを足す。既存の項目と一般設定は触らない。
        case merge
        /// 現在の設定を捨てて、ファイルの内容にそろえる。
        case replace

        var id: String { rawValue }
    }

    /// インポート適用前の設定。
    struct CurrentSettings: Equatable {
        var apps: [DevApp]
        var groups: [AppGroup]
        var editors: [EditorApp]
        var preferredTerminal: EditorApp?
        var hosts: HostsConfiguration

        init(
            apps: [DevApp] = [],
            groups: [AppGroup] = [],
            editors: [EditorApp] = [],
            preferredTerminal: EditorApp? = nil,
            hosts: HostsConfiguration = .empty
        ) {
            self.apps = apps
            self.groups = groups
            self.editors = editors
            self.preferredTerminal = preferredTerminal
            self.hosts = hosts
        }
    }

    /// 適用後の設定一式と、その差分。
    struct ImportOutcome: Equatable {
        var apps: [DevApp]
        var groups: [AppGroup]
        var editors: [EditorApp]
        var preferredTerminal: EditorApp?
        /// nil のときは一般設定を変更しない（結合インポート）。
        var preferences: SettingsArchive.Preferences?
        /// 取り込んだ項目は無効の状態。/etc/hosts への反映は利用者が操作したときに行う。
        var hosts: HostsConfiguration
        var summary: Summary
    }

    struct Summary: Equatable {
        var addedApps = 0
        var skippedApps = 0
        var addedGroups = 0
        var skippedGroups = 0
        var addedEditors = 0
        var skippedEditors = 0
        /// 取り込んだファイルに無いグループを指していたため、未分類に戻したアプリの数。
        var removedGroupMembers = 0
        /// Hosts のグループ・プロファイル・アプリのドメインの合計。
        var addedHostsItems = 0
        var skippedHostsItems = 0
        /// ファイルで ON だった Hosts の項目のうち、「前回の状態に戻す」で ON にできるもの。
        var restorableHostsItems = 0

        var skippedTotal: Int { skippedApps + skippedGroups + skippedEditors + skippedHostsItems }
    }

    // MARK: - File name

    static func fileName(at date: Date) -> String {
        "AppPlanter-Settings-\(RegistryPersistence.timestamp(at: date)).json"
    }

    // MARK: - Encoding

    static func makeArchive(
        apps: [DevApp],
        groups: [AppGroup],
        editors: [EditorApp],
        preferredTerminal: EditorApp?,
        preferences: SettingsArchive.Preferences,
        hosts: HostsConfiguration? = nil,
        appVersion: String,
        at date: Date = Date()
    ) -> SettingsArchive {
        SettingsArchive(
            exportedAt: date,
            appVersion: appVersion,
            apps: apps,
            groups: groups,
            editors: editors,
            preferredTerminal: preferredTerminal,
            preferences: preferences,
            hosts: hosts
        )
    }

    static func encode(_ archive: SettingsArchive) throws -> Data {
        let encoder = JSONEncoder()
        // 人が読めて diff も取れる形にしておく。手で直せることに意味がある。
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    static func decode(_ data: Data) throws -> SettingsArchive {
        guard
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any]
        else {
            throw ImportError.notABackupFile
        }
        guard let version = dictionary["schemaVersion"] as? Int else {
            throw ImportError.notABackupFile
        }
        guard version <= SettingsArchive.currentSchemaVersion else {
            throw ImportError.unsupportedSchemaVersion(found: version)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(SettingsArchive.self, from: data)
        } catch {
            throw ImportError.unreadableContents(error.localizedDescription)
        }
    }

    // MARK: - Applying an import

    static func apply(_ archive: SettingsArchive, to current: CurrentSettings, mode: ImportMode) -> ImportOutcome {
        // 置換は「空の状態に結合する」と同じ。重複の除去も同じ経路を通したい。
        let base = mode == .replace ? CurrentSettings() : current

        let editors = appending(archive.editors, to: base.editors, id: \.id, identity: editorIdentity)

        // グループを先に解決する。同名のグループは 1 つに畳まれるため、
        // 取り込む側の id がどの id に化けたかを知る必要がある。
        let groups = mergingGroups(archive.groups, into: base.groups)

        // 畳まれたグループを指す groupID を、生き残った側の id へ張り替える。
        // 放置すると、そのアプリだけ未分類に落ちる。
        let incomingApps = archive.apps.map { app -> DevApp in
            guard let groupID = app.groupID, let survivor = groups.remap[groupID] else { return app }
            var app = app
            app.groupID = survivor
            return app
        }

        let apps = appending(incomingApps, to: base.apps, id: \.id, identity: appIdentity)

        // 旧形式（所属がグループ側の appIDs にある）アーカイブをここで新モデルへ
        // そろえる。結果に無いグループを指す groupID を nil に落とすのも同じ経路。
        let migrated = AppListMigration.migrate(apps: apps.items, groups: groups.items)

        var summary = Summary()
        summary.addedApps = apps.added
        summary.skippedApps = apps.skipped
        summary.addedEditors = editors.added
        summary.skippedEditors = editors.skipped
        summary.addedGroups = groups.added
        summary.skippedGroups = groups.skipped
        summary.removedGroupMembers = migrated.cleared

        // hosts の項目を持たない古いファイルは、置換でも現在の hosts 設定を残す。
        // ファイルが何も言っていない項目まで空にすると、反映済みの区画だけが取り残される。
        let hosts = mergingHosts(
            archive.hosts,
            into: archive.hosts == nil ? current.hosts : base.hosts,
            appIDRemap: appIDRemap(incoming: archive.apps, existing: base.apps),
            keepingAppIDs: Set(migrated.apps.map(\.id))
        )
        summary.addedHostsItems = hosts.added
        summary.skippedHostsItems = hosts.skipped
        summary.restorableHostsItems = hosts.restorable

        return ImportOutcome(
            apps: migrated.apps,
            groups: migrated.groups,
            editors: editors.items,
            preferredTerminal: mode == .replace ? archive.preferredTerminal : (base.preferredTerminal ?? archive.preferredTerminal),
            preferences: mode == .replace ? archive.preferences : nil,
            hosts: hosts.configuration,
            summary: summary
        )
    }

    // MARK: - Identity

    /// アプリの同一性。別の Mac で書き出したファイルは id が一致するが、
    /// 手で登録し直した後だと id だけ違う同じアプリができるため、名前と
    /// 作業ディレクトリの組でも重複と見なす。
    static func appIdentity(_ app: DevApp) -> String {
        "\(normalizedName(app.name))\u{1}\(normalizedPath(app.workingDirectory))"
    }

    /// コマンドだけのエディタは appPath が空なので、パスで比べると全部が同じ扱いになる。
    /// 代わりにコマンドで比べる。パスと混ざらないよう区切り文字を前に付ける。
    static func editorIdentity(_ editor: EditorApp) -> String {
        guard editor.isCommandOnly else { return normalizedPath(editor.appPath) }
        let command = editor.openScript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "\u{1}command\u{1}\(command)"
    }

    static func groupIdentity(_ group: AppGroup) -> String {
        normalizedName(group.name)
    }

    private static func normalizedName(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalizedPath(_ value: String) -> String {
        var path = value.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        // macOS のファイルシステムは既定で大文字小文字を区別しない
        return path.lowercased()
    }

    // MARK: - Helpers

    /// 既存に対して未登録のものだけを足す。id か自然キーのどちらかが
    /// 一致したら重複として飛ばす。入力側の重複もここで落ちる。
    private static func appending<T>(
        _ incoming: [T],
        to existing: [T],
        id: (T) -> UUID,
        identity: (T) -> String
    ) -> (items: [T], added: Int, skipped: Int) {
        var seenIDs = Set(existing.map(id))
        var seenIdentities = Set(existing.map(identity))
        var items = existing
        var added = 0
        var skipped = 0

        for item in incoming {
            let itemID = id(item)
            let itemIdentity = identity(item)
            guard !seenIDs.contains(itemID), !seenIdentities.contains(itemIdentity) else {
                skipped += 1
                continue
            }
            seenIDs.insert(itemID)
            seenIdentities.insert(itemIdentity)
            items.append(item)
            added += 1
        }

        return (items, added, skipped)
    }

    /// グループの結合。汎用の `appending` と違い、畳まれた id の対応表を返す。
    ///
    /// 同名のグループは 1 つに畳まれる（`groupIdentity`）。そのとき取り込む側の
    /// 旧所属情報（`legacyAppIDs`）を生き残った側へ寄せておかないと、旧形式の
    /// アーカイブを読んだときにメンバーシップが丸ごと消える。
    static func mergingGroups(
        _ incoming: [AppGroup],
        into existing: [AppGroup]
    ) -> (items: [AppGroup], added: Int, skipped: Int, remap: [UUID: UUID]) {
        var items = existing
        var indexByID: [UUID: Int] = [:]
        var indexByIdentity: [String: Int] = [:]
        for (index, group) in items.enumerated() {
            indexByID[group.id] = index
            indexByIdentity[groupIdentity(group)] = index
        }

        var added = 0
        var skipped = 0
        var remap: [UUID: UUID] = [:]

        for group in incoming {
            if let index = indexByID[group.id] ?? indexByIdentity[groupIdentity(group)] {
                skipped += 1
                remap[group.id] = items[index].id
                items[index].legacyAppIDs.append(contentsOf: group.legacyAppIDs)
                continue
            }

            remap[group.id] = group.id
            indexByID[group.id] = items.count
            indexByIdentity[groupIdentity(group)] = items.count
            items.append(group)
            added += 1
        }

        return (items, added, skipped, remap)
    }
}
