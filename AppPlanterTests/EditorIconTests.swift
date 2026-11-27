import XCTest
@testable import AppPlanter

final class EditorIconTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    /// アイコン指定の無い古いデータは、標準のアイコンとして読める。
    func testOldEditorWithoutIconDecodes() throws {
        let id = UUID()
        let editor = try decode(EditorApp.self, #"{"id":"\#(id.uuidString)","name":"Cursor","appPath":"/Applications/Cursor.app","shortLabel":"CU"}"#)
        XCTAssertNil(editor.icon)
        XCTAssertEqual(editor.name, "Cursor")
    }

    func testRoundTripKeepsIcon() throws {
        let editor = EditorApp(name: "CLI", appPath: "", shortLabel: "CL", openScript: "cursor .",
                               icon: EditorIcon(symbolName: "hammer.fill", color: .orange))
        let decoded = try JSONDecoder().decode(EditorApp.self, from: JSONEncoder().encode(editor))
        XCTAssertEqual(decoded, editor)
    }

    /// 将来の色や欠けたキーで、エディタの登録全体を壊さない。
    func testUnknownColorAndMissingSymbolFallBack() throws {
        let icon = try decode(EditorIcon.self, #"{"color":"ultraviolet"}"#)
        XCTAssertEqual(icon, EditorIcon(symbolName: EditorIconCatalog.defaultSymbol, color: .gray))
    }

    @MainActor
    func testCatalogHasNoDuplicatesAndKnownSymbols() {
        XCTAssertEqual(Set(EditorIconCatalog.symbols).count, EditorIconCatalog.symbols.count)
        XCTAssertTrue(EditorIconCatalog.symbols.contains(EditorIconCatalog.defaultSymbol))
        for symbol in EditorIconCatalog.symbols {
            XCTAssertTrue(isKnownSymbol(symbol), symbol)
        }
        XCTAssertFalse(isKnownSymbol("not.a.real.symbol"))
        XCTAssertFalse(isKnownSymbol("  "))
    }

    /// バックアップにもアイコンが載る。
    func testSettingsArchiveCarriesIcon() throws {
        let icon = EditorIcon(symbolName: "leaf", color: .green)
        let archive = SettingsBackup.makeArchive(
            apps: [], groups: [],
            editors: [EditorApp(name: "Zed", appPath: "", shortLabel: "ZE", openScript: "zed .", icon: icon)],
            preferredTerminal: nil,
            preferences: .init(showWindowAtLaunch: true, notifyOnCrash: false, notifyOnStart: false),
            appVersion: "1.0.0"
        )
        let decoded = try SettingsBackup.decode(SettingsBackup.encode(archive))
        XCTAssertEqual(decoded.editors.first?.icon, icon)
    }
}
