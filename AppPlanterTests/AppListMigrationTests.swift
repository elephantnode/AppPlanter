import XCTest
@testable import AppPlanter

final class AppListMigrationTests: XCTestCase {

    private let appsKey = "registeredDevApps"
    private let groupsKey = "registeredAppGroups"
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        (suiteName, defaults) = TestDefaults.make("AppListMigration")
        // removePersistentDomain だけに頼らない。cfprefsd の書き戻しと競合して
        // 前のテストが立てた移行バージョンが残ることがあり、そうなると
        // 「移行が走らない」形でしか失敗せず原因が分かりにくい。
        defaults.removeObject(forKey: appsKey)
        defaults.removeObject(forKey: groupsKey)
        defaults.set(0, forKey: AppListMigration.schemaVersionKey)
    }

    override func tearDown() {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func makeApp(name: String = "app", groupID: UUID? = nil) -> DevApp {
        DevApp(name: name, workingDirectory: "/tmp/\(name)", shellCommand: "npm run dev", groupID: groupID)
    }

    // MARK: - モデル層

    func testAssignsGroupIDFromLegacyMembership() {
        let app = makeApp(name: "web")
        let group = AppGroup(name: "frontend", legacyAppIDs: [app.id])

        let result = AppListMigration.migrate(apps: [app], groups: [group])

        XCTAssertTrue(result.didChange)
        XCTAssertEqual(result.apps.first?.groupID, group.id)
        XCTAssertEqual(result.cleared, 0)
    }

    /// 複数グループに属していたアプリは、groups 配列順で最初のグループへ寄る。
    func testAppInSeveralGroupsGoesToTheFirstGroupInGroupOrder() {
        let app = makeApp(name: "web")
        let first = AppGroup(name: "frontend", legacyAppIDs: [app.id])
        let second = AppGroup(name: "everything", legacyAppIDs: [app.id])

        let result = AppListMigration.migrate(apps: [app], groups: [second, first])

        // タイブレークは apps の順ではなく groups の順。
        XCTAssertEqual(result.apps.first?.groupID, second.id)
    }

    func testKeepsAnExistingValidGroupID() {
        let keep = AppGroup(name: "keep")
        let other = AppGroup(name: "other")
        let app = makeApp(name: "web", groupID: keep.id)
        let otherWithLegacy = AppGroup(id: other.id, name: other.name, legacyAppIDs: [app.id])

        let result = AppListMigration.migrate(apps: [app], groups: [otherWithLegacy, keep])

        XCTAssertEqual(result.apps.first?.groupID, keep.id)
    }

    func testClearsAGroupIDThatPointsNowhere() {
        let app = makeApp(name: "web", groupID: UUID())

        let result = AppListMigration.migrate(apps: [app], groups: [])

        XCTAssertTrue(result.didChange)
        XCTAssertNil(result.apps.first?.groupID)
        XCTAssertEqual(result.cleared, 1)
    }

    func testEmptiesLegacyAppIDs() {
        let app = makeApp(name: "web")
        let group = AppGroup(name: "frontend", legacyAppIDs: [app.id])

        let result = AppListMigration.migrate(apps: [app], groups: [group])

        XCTAssertEqual(result.groups.first?.legacyAppIDs, [])
    }

    func testLegacyIDsForAppsThatNoLongerExistAreIgnored() {
        let group = AppGroup(name: "frontend", legacyAppIDs: [UUID()])

        let result = AppListMigration.migrate(apps: [], groups: [group])

        XCTAssertEqual(result.cleared, 0)
        XCTAssertEqual(result.groups.first?.legacyAppIDs, [])
    }

    func testAlreadyMigratedDataIsUnchanged() {
        let group = AppGroup(name: "frontend")
        let app = makeApp(name: "web", groupID: group.id)

        let result = AppListMigration.migrate(apps: [app], groups: [group])

        XCTAssertFalse(result.didChange)
        XCTAssertEqual(result.apps, [app])
        XCTAssertEqual(result.groups, [group])
    }

    // MARK: - UserDefaults 層

    /// 旧バージョンが書いた形の生 JSON を流し込む。
    /// AppGroup.encode(to:) は legacyAppIDs を書き出さないので、エンコーダ経由では
    /// 移行対象のデータを作れない。
    private func seedLegacy(apps: [DevApp], groupID: UUID, groupName: String, memberIDs: [UUID]) {
        defaults.set(try! JSONEncoder().encode(apps), forKey: appsKey)

        let members = memberIDs.map { "\"\($0.uuidString)\"" }.joined(separator: ",")
        let groupsJSON = """
        [{"id":"\(groupID.uuidString)","name":"\(groupName)","appIDs":[\(members)]}]
        """
        defaults.set(Data(groupsJSON.utf8), forKey: groupsKey)
    }

    private func storedApps() throws -> [DevApp] {
        let data = try XCTUnwrap(defaults.data(forKey: appsKey))
        return try JSONDecoder().decode([DevApp].self, from: data)
    }

    func testMigratesStoredDataAndRunsOnlyOnce() throws {
        let app = makeApp(name: "web")
        let groupID = UUID()
        seedLegacy(apps: [app], groupID: groupID, groupName: "frontend", memberIDs: [app.id])

        XCTAssertTrue(AppListMigration.migrateStoredDataIfNeeded(defaults: defaults, backingUp: false))
        XCTAssertEqual(try storedApps().first?.groupID, groupID)
        XCTAssertEqual(defaults.integer(forKey: AppListMigration.schemaVersionKey), AppListMigration.currentSchemaVersion)

        // 2 回目は何もしない。
        XCTAssertFalse(AppListMigration.migrateStoredDataIfNeeded(defaults: defaults, backingUp: false))
    }

    /// 回帰テスト: 読めないデータがあるときは一切書かない。
    /// バージョンキーも立てず、生バイトもそのまま残す（退避とアラートは
    /// 各ストアの load() の担当で、ここで触るとバックアップが二重になる）。
    func testCorruptDataAbortsWithoutWritingAnything() {
        let corrupt = Data([0xFF, 0xFE])
        defaults.set(corrupt, forKey: appsKey)
        let groups = try! JSONEncoder().encode([AppGroup(name: "frontend", legacyAppIDs: [UUID()])])
        defaults.set(groups, forKey: groupsKey)

        XCTAssertFalse(AppListMigration.migrateStoredDataIfNeeded(defaults: defaults, backingUp: false))

        XCTAssertEqual(defaults.data(forKey: appsKey), corrupt)
        XCTAssertEqual(defaults.data(forKey: groupsKey), groups)
        // バージョンを進めない。次回起動で再試行できるようにするため。
        XCTAssertEqual(defaults.integer(forKey: AppListMigration.schemaVersionKey), 0)
    }

    /// 新規インストールで登録データのキーを実体化させない。
    func testFreshInstallDoesNotCreateRegistryKeys() {
        XCTAssertFalse(AppListMigration.migrateStoredDataIfNeeded(defaults: defaults, backingUp: false))

        XCTAssertNil(defaults.data(forKey: appsKey))
        XCTAssertNil(defaults.data(forKey: groupsKey))
        XCTAssertEqual(defaults.integer(forKey: AppListMigration.schemaVersionKey), AppListMigration.currentSchemaVersion)
    }
}
