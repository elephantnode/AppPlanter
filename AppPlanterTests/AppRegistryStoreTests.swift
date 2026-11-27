import XCTest
@testable import AppPlanter

final class AppRegistryStoreTests: XCTestCase {

    private let appsKey = "registeredDevApps"
    private var suiteName: String!
    /// スレッドセーフだが Sendable ではないので、各テストでは nonisolated(unsafe) で MainActor へ渡す。
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        (suiteName, defaults) = TestDefaults.make("AppRegistryStore")
    }

    override func tearDown() {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testSaveAndLoadApps() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let appID = UUID()
        let app = DevApp(
            id: appID,
            name: "Frontend",
            workingDirectory: "/tmp/frontend",
            shellCommand: "npm run dev",
            localURL: "http://localhost:3000"
        )

        await MainActor.run {
            let writer = AppRegistryStore(defaults: defaults)
            writer.add(app)
        }

        await MainActor.run {
            let reader = AppRegistryStore(defaults: defaults)
            XCTAssertEqual(reader.apps.count, 1)
            XCTAssertEqual(reader.apps.first?.id, appID)
            XCTAssertEqual(reader.apps.first?.name, "Frontend")
            XCTAssertNil(reader.persistenceError)
        }
    }

    func testLoadFailureSetsPersistenceErrorAndStartsEmpty() async {
        nonisolated(unsafe) let defaults = self.defaults!
        defaults.set(Data([0x00, 0x01, 0x02]), forKey: appsKey)

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            XCTAssertTrue(store.apps.isEmpty)
            XCTAssertNotNil(store.persistenceError)
        }
    }

    /// 回帰テスト: 読み込みに失敗しても、保存済みの元データを破壊してはならない。
    /// 以前は catch 節の `apps = []` が didSet 経由で save() を呼び、
    /// 読めなかったデータを空配列で恒久的に上書きしていた。
    func testLoadFailureDoesNotOverwriteStoredData() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let corrupt = Data([0x00, 0x01, 0x02])
        defaults.set(corrupt, forKey: appsKey)

        await MainActor.run {
            _ = AppRegistryStore(defaults: defaults)
        }

        XCTAssertEqual(
            defaults.data(forKey: appsKey),
            corrupt,
            "読み込みに失敗した元データが上書きされている"
        )
    }

    /// 保存データがない初回起動では、何も書き込まないこと。
    func testFirstLaunchDoesNotWriteEmptyArray() async {
        nonisolated(unsafe) let defaults = self.defaults!

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            XCTAssertTrue(store.apps.isEmpty)
        }

        XCTAssertNil(defaults.data(forKey: appsKey))
    }

    func testGroupIDRoundTrips() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let groupID = UUID()

        await MainActor.run {
            let writer = AppRegistryStore(defaults: defaults)
            writer.add(DevApp(name: "web", workingDirectory: "/tmp/web", shellCommand: "npm run dev", groupID: groupID))
        }

        await MainActor.run {
            let reader = AppRegistryStore(defaults: defaults)
            XCTAssertEqual(reader.apps.first?.groupID, groupID)
        }
    }

    /// 後方互換の要: groupID を持たない旧 JSON も読めること。
    /// 非 Optional で追加していたら、既存ユーザーの登録データが全滅する。
    func testLoadsOldJSONWithoutGroupID() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let id = UUID()
        let legacyJSON = """
        [{"id":"\(id.uuidString)","name":"web","workingDirectory":"/tmp/web","shellCommand":"npm run dev"}]
        """
        defaults.set(Data(legacyJSON.utf8), forKey: appsKey)

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            XCTAssertNil(store.persistenceError)
            XCTAssertEqual(store.apps.first?.id, id)
            XCTAssertNil(store.apps.first?.groupID)
        }
    }

    /// 後方互換の要: showsInMenuBar を持たない旧 JSON も読め、既定は「表示する」。
    /// 合成 Codable のままだと keyNotFound で配列全体が落ち、登録済みアプリが消える。
    func testLoadsOldJSONWithoutShowsInMenuBar() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let id = UUID()
        let legacyJSON = """
        [{"id":"\(id.uuidString)","name":"web","workingDirectory":"/tmp/web","shellCommand":"npm run dev"}]
        """
        defaults.set(Data(legacyJSON.utf8), forKey: appsKey)

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            XCTAssertNil(store.persistenceError)
            XCTAssertEqual(store.apps.count, 1, "旧データが読めずアプリが消えている")
            XCTAssertEqual(store.apps.first?.showsInMenuBar, true)
        }
    }

    func testShowsInMenuBarRoundTrips() async {
        nonisolated(unsafe) let defaults = self.defaults!

        await MainActor.run {
            let writer = AppRegistryStore(defaults: defaults)
            writer.add(DevApp(name: "web", workingDirectory: "/tmp/web", shellCommand: "npm run dev", showsInMenuBar: false))
        }

        await MainActor.run {
            let reader = AppRegistryStore(defaults: defaults)
            XCTAssertEqual(reader.apps.first?.showsInMenuBar, false)
        }
    }

    func testSetShowsInMenuBarOnlyAffectsTargetApp() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let web = DevApp(name: "web", workingDirectory: "/tmp/web", shellCommand: "a")
        let api = DevApp(name: "api", workingDirectory: "/tmp/api", shellCommand: "b")

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            store.apps = [web, api]

            store.setShowsInMenuBar(false, for: web.id)
            XCTAssertEqual(store.apps.first(where: { $0.id == web.id })?.showsInMenuBar, false)
            XCTAssertEqual(store.apps.first(where: { $0.id == api.id })?.showsInMenuBar, true)

            store.setShowsInMenuBar(true, for: web.id)
            XCTAssertTrue(store.apps.allSatisfy(\.showsInMenuBar))
        }
    }

    func testSetGroupAndClearGroup() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let groupID = UUID()
        let web = DevApp(name: "web", workingDirectory: "/tmp/web", shellCommand: "a")
        let api = DevApp(name: "api", workingDirectory: "/tmp/api", shellCommand: "b")

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            store.apps = [web, api]

            store.setGroup(groupID, for: [web.id])
            XCTAssertEqual(store.apps.first(where: { $0.id == web.id })?.groupID, groupID)
            XCTAssertNil(store.apps.first(where: { $0.id == api.id })?.groupID)

            store.clearGroup(groupID)
            XCTAssertTrue(store.apps.allSatisfy { $0.groupID == nil })
        }
    }

    func testMoveWithinSectionKeepsOtherAppsInPlace() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let groupID = UUID()
        let a = DevApp(name: "a", workingDirectory: "/tmp/a", shellCommand: "x", groupID: groupID)
        let other = DevApp(name: "other", workingDirectory: "/tmp/other", shellCommand: "x")
        let b = DevApp(name: "b", workingDirectory: "/tmp/b", shellCommand: "x", groupID: groupID)

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            store.apps = [a, other, b]

            store.move(from: IndexSet(integer: 1), to: 0, within: [a.id, b.id])

            XCTAssertEqual(store.apps.map(\.name), ["b", "other", "a"])
        }
    }

    /// 読み込み失敗後でも、ユーザーが明示的に追加した内容は保存されること。
    func testAddAfterLoadFailureSavesNormally() async {
        nonisolated(unsafe) let defaults = self.defaults!
        defaults.set(Data([0x00, 0x01, 0x02]), forKey: appsKey)

        await MainActor.run {
            let store = AppRegistryStore(defaults: defaults)
            store.add(DevApp(name: "Recovered", workingDirectory: "/tmp", shellCommand: "make"))
        }

        await MainActor.run {
            let reader = AppRegistryStore(defaults: defaults)
            XCTAssertEqual(reader.apps.count, 1)
            XCTAssertEqual(reader.apps.first?.name, "Recovered")
        }
    }
}
