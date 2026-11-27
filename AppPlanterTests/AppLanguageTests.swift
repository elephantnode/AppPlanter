import XCTest
@testable import AppPlanter

/// 実際の言語設定には触れない。
@MainActor
final class AppLanguageTests: XCTestCase {
    private final class Memory {
        var value: [String]?
        var system = ["ja-JP", "en-US"]
        var writes = 0
        var storage: AppLanguageStorage {
            AppLanguageStorage(read: { self.value }, write: { self.value = $0; self.writes += 1 }, systemLanguages: { self.system })
        }
    }

    func testReadsAppLanguages() {
        XCTAssertEqual(AppLanguage(appleLanguages: nil), .system)
        XCTAssertEqual(AppLanguage(appleLanguages: []), .system)
        XCTAssertEqual(AppLanguage(appleLanguages: ["ja"]), .japanese)
        XCTAssertEqual(AppLanguage(appleLanguages: ["ja-JP", "en"]), .japanese)
        XCTAssertEqual(AppLanguage(appleLanguages: ["en-GB"]), .english)
        XCTAssertEqual(AppLanguage(appleLanguages: ["fr-FR"]), .system)
        XCTAssertEqual(AppLanguage(appleLanguages: ["system"]), .system)
    }

    func testEffectiveLanguage() {
        XCTAssertEqual(AppLanguage.japanese.effectiveCode(systemLanguages: ["en-US"]), "ja")
        XCTAssertEqual(AppLanguage.system.effectiveCode(systemLanguages: ["ja-JP", "en-US"]), "ja")
        XCTAssertEqual(AppLanguage.system.effectiveCode(systemLanguages: ["fr-FR", "ja-JP"]), "ja")
        XCTAssertEqual(AppLanguage.system.effectiveCode(systemLanguages: ["fr-FR"]), "en")
        XCTAssertEqual(AppLanguage.system.effectiveCode(systemLanguages: []), "en")
    }

    func testSelectingWritesAndAsksForRelaunchOnlyWhenTheLanguageChanges() {
        let memory = Memory()
        let store = AppLanguageStore(storage: memory.storage, activeCode: "ja")
        XCTAssertEqual(store.selection, .system)
        XCTAssertFalse(store.needsRelaunch)

        store.select(.japanese)
        XCTAssertEqual(memory.value, ["ja"])
        XCTAssertFalse(store.needsRelaunch)

        store.select(.english)
        XCTAssertEqual(memory.value, ["en"])
        XCTAssertTrue(store.needsRelaunch)

        store.select(.system)
        XCTAssertNil(memory.value)
        XCTAssertFalse(store.needsRelaunch)
    }

    func testSelectingTheSameLanguageWritesNothing() {
        let memory = Memory()
        memory.value = ["fr-FR"]
        let store = AppLanguageStore(storage: memory.storage, activeCode: "en")
        store.select(.system)
        XCTAssertEqual(memory.writes, 0)
        XCTAssertEqual(memory.value, ["fr-FR"])
    }

    func testRefreshFollowsSystemSettings() {
        let memory = Memory()
        let store = AppLanguageStore(storage: memory.storage, activeCode: "ja")
        memory.value = ["en-US"]
        store.refresh()
        XCTAssertEqual(store.selection, .english)
        XCTAssertEqual(memory.writes, 0)
    }

    func testBackupCarriesLanguageAndIgnoresUnknownValues() throws {
        func preferences(_ json: String) throws -> SettingsArchive.Preferences {
            try JSONDecoder().decode(SettingsArchive.Preferences.self, from: Data(json.utf8))
        }
        let original = SettingsArchive.Preferences(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true, language: .japanese)
        XCTAssertEqual(try JSONDecoder().decode(SettingsArchive.Preferences.self, from: JSONEncoder().encode(original)), original)
        XCTAssertNil(try preferences("{}").language)
        XCTAssertNil(try preferences(#"{"language":"tlh"}"#).language)
        XCTAssertNil(try preferences(#"{"language":3}"#).language)
        XCTAssertEqual(try preferences(#"{"language":"system"}"#).language, .system)
    }
}
