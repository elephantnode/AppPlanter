import XCTest
@testable import AppPlanter

final class GroupRegistryStoreTests: XCTestCase {

    private let groupsKey = "registeredAppGroups"
    private var suiteName: String!
    /// スレッドセーフだが Sendable ではないので、各テストでは nonisolated(unsafe) で MainActor へ渡す。
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        (suiteName, defaults) = TestDefaults.make("GroupRegistryStore")
    }

    override func tearDown() {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testSaveAndLoadGroups() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let group = AppGroup(name: "Core")

        await MainActor.run {
            let writer = GroupRegistryStore(defaults: defaults)
            writer.add(group)
        }

        await MainActor.run {
            let reader = GroupRegistryStore(defaults: defaults)
            XCTAssertEqual(reader.groups.count, 1)
            XCTAssertEqual(reader.groups.first?.name, "Core")
            XCTAssertEqual(reader.groups.first?.id, group.id)
            XCTAssertNil(reader.persistenceError)
        }
    }

    /// 所属情報は DevApp.groupID に移したので、新しく書き出す JSON には
    /// appIDs を含めない（二重の情報源を作らないため）。
    func testSaveDoesNotWriteLegacyAppIDs() async {
        nonisolated(unsafe) let defaults = self.defaults!

        await MainActor.run {
            let writer = GroupRegistryStore(defaults: defaults)
            writer.add(AppGroup(name: "Core", legacyAppIDs: [UUID()]))
        }

        let data = try! XCTUnwrap(defaults.data(forKey: groupsKey))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("appIDs"), json)
    }

    /// 旧バージョンが書いた appIDs 付きの JSON も読めること。
    /// 移行（AppListMigration）はこの値を読んで DevApp.groupID に移す。
    func testLoadsLegacyAppIDsFromOldFormat() async throws {
        nonisolated(unsafe) let defaults = self.defaults!
        let groupID = UUID()
        let appID = UUID()
        let legacyJSON = """
        [{"id":"\(groupID.uuidString)","name":"Core","appIDs":["\(appID.uuidString)"]}]
        """
        defaults.set(Data(legacyJSON.utf8), forKey: groupsKey)

        await MainActor.run {
            let store = GroupRegistryStore(defaults: defaults)
            XCTAssertNil(store.persistenceError)
            XCTAssertEqual(store.groups.first?.legacyAppIDs, [appID])
        }
    }

    /// 回帰テスト: 読み込み失敗時に元データを破壊しないこと。
    func testLoadFailureDoesNotOverwriteStoredData() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let corrupt = Data([0xFF, 0xFE])
        defaults.set(corrupt, forKey: groupsKey)

        await MainActor.run {
            let store = GroupRegistryStore(defaults: defaults)
            XCTAssertTrue(store.groups.isEmpty)
            XCTAssertNotNil(store.persistenceError)
        }

        XCTAssertEqual(defaults.data(forKey: groupsKey), corrupt)
    }
}
