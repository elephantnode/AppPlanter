import XCTest
@testable import AppPlanter

final class AppNameConflictTests: XCTestCase {
    private let site = DevApp(name: "My Site", workingDirectory: "/Users/x/site", shellCommand: "npm start")
    private let api = DevApp(name: "api", workingDirectory: "/Users/x/api", shellCommand: "npm start")

    private func conflict(_ name: String, editing original: DevApp? = nil, in apps: [DevApp]? = nil) -> String? {
        AppNameConflict.conflictingApp(for: name, editing: original, in: apps ?? [site, api])?.name
    }

    func testDifferentNameDoesNotConflict() {
        XCTAssertNil(conflict("web"))
        XCTAssertNil(conflict(""))
        XCTAssertNil(conflict("   "))
    }

    /// ログファイルの名前が同じになるもの（大文字小文字、前後の空白、空白と `_`、正規化の違い）は、すべてぶつかる。
    func testNamesThatShareALogFileConflict() {
        XCTAssertEqual(conflict("My Site"), "My Site")
        XCTAssertEqual(conflict("my site"), "My Site")
        XCTAssertEqual(conflict("  My Site \n"), "My Site")
        XCTAssertEqual(conflict("my_site"), "My Site")
        XCTAssertEqual(conflict("API"), "api")
        let composed = DevApp(name: "caf\u{E9}", workingDirectory: "/x", shellCommand: "")
        XCTAssertEqual(conflict("cafe\u{301}", in: [composed]), "caf\u{E9}")
    }

    /// 編集中のアプリは自分自身とはぶつからない。ほかのアプリの名前に変えると止める。
    func testEditingComparesOnlyWithOtherApps() {
        XCTAssertNil(conflict("My Site", editing: site))
        XCTAssertNil(conflict("my site", editing: site))
        XCTAssertEqual(conflict("api", editing: site), "api")
    }

    /// 以前から重複している 2 つのアプリも、名前を変えなければ編集して保存できる。
    func testExistingDuplicateCanStillBeSavedUnderItsOwnName() {
        let twin = DevApp(name: "My Site", workingDirectory: "/Users/x/site2", shellCommand: "npm start")
        XCTAssertNil(conflict("My Site", editing: twin, in: [site, twin]))
        XCTAssertEqual(conflict("api", editing: twin, in: [site, twin, api]), "api")
    }
}
