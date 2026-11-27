import Foundation

/// 「1 アプリが複数グループに所属できる」旧モデルから
/// 「1 アプリ = 最大 1 グループ」の新モデルへの片寄せ。
///
/// モデル層の純粋関数（`migrate`）と UserDefaults 層の薄いラッパ
/// （`migrateStoredDataIfNeeded`）に分けてある。前者はバックアップの
/// インポート経路（`SettingsBackup.apply`）からも呼ぶ。
nonisolated enum AppListMigration {

    /// UserDefaults 上の移行済みバージョン。
    static let schemaVersionKey = "appListSchemaVersion"
    /// 所属情報を `DevApp.groupID` へ移した版。
    static let currentSchemaVersion = 1

    private static let appsKey = "registeredDevApps"
    private static let groupsKey = "registeredAppGroups"

    struct Result: Equatable {
        var apps: [DevApp]
        var groups: [AppGroup]
        /// 存在しないグループを指していたため nil に落とした所属の数。
        var cleared: Int
        var didChange: Bool
    }

    // MARK: - モデル層（純粋）

    /// 旧 `AppGroup.legacyAppIDs` から各アプリの `groupID` を決める。
    ///
    /// - 既に実在するグループを指している `groupID` は触らない。
    /// - そうでなければ、**`groups` 配列順で最初に**そのアプリを含むグループへ寄せる
    ///   （タイブレークは `apps` の順ではなく `groups` の順）。
    /// - どのグループも指さない `groupID` は nil に落とす。
    /// - 出力のグループは `legacyAppIDs` を空にする。レガシーフィールドを残すと
    ///   後から新しい情報源と競合する。
    static func migrate(apps: [DevApp], groups: [AppGroup]) -> Result {
        let existingGroupIDs = Set(groups.map(\.id))

        // 旧所属表。groups 配列順で最初に現れたグループが勝つ。
        var legacyOwner: [UUID: UUID] = [:]
        for group in groups {
            for appID in group.legacyAppIDs where legacyOwner[appID] == nil {
                legacyOwner[appID] = group.id
            }
        }

        var cleared = 0
        var didChange = false

        let migratedApps = apps.map { app -> DevApp in
            if let current = app.groupID, existingGroupIDs.contains(current) {
                return app
            }

            var app = app
            let resolved = legacyOwner[app.id]
            if app.groupID != resolved {
                if app.groupID != nil && resolved == nil {
                    cleared += 1
                }
                app.groupID = resolved
                didChange = true
            }
            return app
        }

        let migratedGroups = groups.map { group -> AppGroup in
            guard !group.legacyAppIDs.isEmpty else { return group }
            didChange = true
            var group = group
            group.legacyAppIDs = []
            return group
        }

        return Result(apps: migratedApps, groups: migratedGroups, cleared: cleared, didChange: didChange)
    }

    // MARK: - UserDefaults 層

    /// 保存済みデータを 1 度だけ移行する。実際に書き換えたら true。
    ///
    /// ストアより先に、生の UserDefaults に対して走らせること。
    /// `AppRegistryStore` と `GroupRegistryStore` は互いを知らないまま各自の init で
    /// load() するため、ロード後にストア経由で直すと 2 ストアの順序問題と
    /// `isLoading` ガード付き didSet の相互作用を抱え込む。
    ///
    /// - Parameter backingUp: 書き換え前の生データを ~/.appplanter/backups へ退避するか。
    ///   テストからはファイル副作用を避けるため false を渡す。
    @discardableResult
    static func migrateStoredDataIfNeeded(defaults: UserDefaults, backingUp: Bool = true) -> Bool {
        guard defaults.integer(forKey: schemaVersionKey) < currentSchemaVersion else { return false }

        let appsData = defaults.data(forKey: appsKey)
        let groupsData = defaults.data(forKey: groupsKey)

        let apps: [DevApp]
        let groups: [AppGroup]
        do {
            let decoder = JSONDecoder()
            apps = try appsData.map { try decoder.decode([DevApp].self, from: $0) } ?? []
            groups = try groupsData.map { try decoder.decode([AppGroup].self, from: $0) } ?? []
        } catch {
            // 読めないデータがあるときは何も書かず、バージョンキーも立てない。
            // 生バイトはそのまま残し、退避とアラートは各ストアの load() に任せる
            // （ここで退避すると 1 つの問題に対してバックアップが 2 つできる）。
            // ユーザーが手で復旧したら次回起動で再試行される。
            return false
        }

        let result = migrate(apps: apps, groups: groups)

        if result.didChange {
            let encoder = JSONEncoder()
            let encodedApps: Data
            let encodedGroups: Data
            do {
                encodedApps = try encoder.encode(result.apps)
                encodedGroups = try encoder.encode(result.groups)
            } catch {
                return false
            }

            if backingUp {
                // 設定の唯一のコピーを一方向に書き換えるので、直前の姿を残す。
                let date = Date()
                if let appsData {
                    RegistryPersistence.write(
                        appsData,
                        fileName: preMigrationBackupFileName(for: appsKey, at: date),
                        describedAs: "pre-migration \(appsKey)"
                    )
                }
                if let groupsData {
                    RegistryPersistence.write(
                        groupsData,
                        fileName: preMigrationBackupFileName(for: groupsKey, at: date),
                        describedAs: "pre-migration \(groupsKey)"
                    )
                }
            }

            // 元々キーが無かったものは作らない。新規インストールで空配列を
            // 実体化させないため（AppRegistryStore の「初回起動で書かない」規約）。
            if appsData != nil {
                defaults.set(encodedApps, forKey: appsKey)
            }
            if groupsData != nil {
                defaults.set(encodedGroups, forKey: groupsKey)
            }
        }

        defaults.set(currentSchemaVersion, forKey: schemaVersionKey)
        return result.didChange
    }

    static func preMigrationBackupFileName(for key: String, at date: Date) -> String {
        "\(key)-before-migration-\(RegistryPersistence.timestamp(at: date)).json"
    }
}
