import XCTest
@testable import AppPlanter

final class EditorRegistryStoreTests: XCTestCase {

    private let editorsKey = "registeredEditorApps"
    private let terminalKey = "preferredTerminalApp"
    private var suiteName: String!
    /// スレッドセーフだが Sendable ではないので、各テストでは nonisolated(unsafe) で MainActor へ渡す。
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        (suiteName, defaults) = TestDefaults.make("EditorRegistryStore")
    }

    override func tearDown() {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testSaveAndLoadEditorsAndTerminal() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let editor = EditorApp(name: "Cursor", appPath: "/Applications/Cursor.app", shortLabel: "CU")
        let terminal = EditorApp(name: "iTerm", appPath: "/Applications/iTerm.app", shortLabel: "IT")

        await MainActor.run {
            let writer = EditorRegistryStore(defaults: defaults)
            writer.add(editor)
            writer.setTerminal(terminal)
        }

        await MainActor.run {
            let reader = EditorRegistryStore(defaults: defaults)
            XCTAssertEqual(reader.editors.count, 1)
            XCTAssertEqual(reader.editors.first?.name, "Cursor")
            XCTAssertEqual(reader.preferredTerminal?.name, "iTerm")
            XCTAssertNil(reader.persistenceError)
        }
    }

    /// つまみでの並び替えが保存されること。
    func testMoveReordersAndPersists() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let names = ["Cursor", "Zed", "Xcode"]

        await MainActor.run {
            let store = EditorRegistryStore(defaults: defaults)
            names.forEach { store.add(EditorApp(name: $0, appPath: "/Applications/\($0).app", shortLabel: "E")) }
            let ids = store.editors.map(\.id)

            store.move(from: [0], to: 3, within: ids)
            XCTAssertEqual(store.editors.map(\.name), ["Zed", "Xcode", "Cursor"])
        }

        await MainActor.run {
            XCTAssertEqual(EditorRegistryStore(defaults: defaults).editors.map(\.name), ["Zed", "Xcode", "Cursor"])
        }
    }

    /// 回帰テスト: 読み込み失敗時に元データを破壊しないこと。
    func testLoadFailureDoesNotOverwriteStoredData() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let corrupt = Data([0x7B, 0x00])
        defaults.set(corrupt, forKey: editorsKey)

        await MainActor.run {
            let store = EditorRegistryStore(defaults: defaults)
            XCTAssertTrue(store.editors.isEmpty)
            XCTAssertNotNil(store.persistenceError)
        }

        XCTAssertEqual(defaults.data(forKey: editorsKey), corrupt)
    }

    /// ターミナル設定の読み込みが、登録済みエディタの保存を誘発しないこと。
    func testLoadingTerminalDoesNotRewriteEditors() async {
        nonisolated(unsafe) let defaults = self.defaults!
        let terminal = EditorApp(name: "iTerm", appPath: "/Applications/iTerm.app", shortLabel: "IT")
        defaults.set(try! JSONEncoder().encode(terminal), forKey: terminalKey)

        await MainActor.run {
            let store = EditorRegistryStore(defaults: defaults)
            XCTAssertEqual(store.preferredTerminal?.name, "iTerm")
        }

        XCTAssertNil(defaults.data(forKey: editorsKey))
    }
}
