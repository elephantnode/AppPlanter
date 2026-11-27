import XCTest
@testable import AppPlanter

/// 色が原因で、登録データが読めなくならないことを確かめる。
@MainActor
final class ItemColorTests: XCTestCase {
    private let id = "00000000-0000-0000-0000-000000000001"

    private func app(colorJSON: String) throws -> DevApp {
        let json = #"{"id":"\#(id)","name":"A","workingDirectory":"/","shellCommand":""\#(colorJSON)}"#
        return try JSONDecoder().decode(DevApp.self, from: Data(json.utf8))
    }
    private func group(colorJSON: String) throws -> AppGroup {
        try JSONDecoder().decode(AppGroup.self, from: Data(#"{"id":"\#(id)","name":"G"\#(colorJSON)}"#.utf8))
    }

    func testOldDataWithoutColorIsAutomatic() throws {
        XCTAssertNil(try app(colorJSON: "").color)
        XCTAssertNil(try group(colorJSON: "").color)
    }

    func testUnknownOrBrokenColorKeepsTheItem() throws {
        for value in [#","color":"ultraviolet""#, #","color":7"#, #","color":null"#, #","color":{}"#] {
            XCTAssertEqual(try app(colorJSON: value).name, "A")
            XCTAssertNil(try app(colorJSON: value).color)
            XCTAssertEqual(try group(colorJSON: value).name, "G")
            XCTAssertNil(try group(colorJSON: value).color)
        }
    }

    func testRoundTripForEveryColor() throws {
        for color in ItemColor.allCases {
            let app = DevApp(name: "A", workingDirectory: "/", shellCommand: "", color: color)
            XCTAssertEqual(try JSONDecoder().decode(DevApp.self, from: JSONEncoder().encode(app)), app)
            let group = AppGroup(name: "G", color: color)
            XCTAssertEqual(try JSONDecoder().decode(AppGroup.self, from: JSONEncoder().encode(group)), group)
        }
    }

    func testSetColorPersistsOnlyForTheTarget() {
        let (suite, defaults) = TestDefaults.make("ItemColor")
        defer { TestDefaults.tearDown(suiteName: suite, defaults: defaults) }
        let store = AppRegistryStore(defaults: defaults)
        let first = DevApp(name: "A", workingDirectory: "/a", shellCommand: "")
        store.add(first)
        store.add(DevApp(name: "B", workingDirectory: "/b", shellCommand: ""))
        store.setColor(.green, for: first.id)
        XCTAssertEqual(AppRegistryStore(defaults: defaults).apps.map(\.color), [.green, nil])
        store.setColor(nil, for: first.id)
        XCTAssertEqual(AppRegistryStore(defaults: defaults).apps.map(\.color), [nil, nil])
    }

    func testBackupKeepsColors() throws {
        let group = AppGroup(name: "G", color: .pink)
        let app = DevApp(name: "A", workingDirectory: "/a", shellCommand: "", groupID: group.id, color: .blue)
        let archive = SettingsBackup.makeArchive(
            apps: [app], groups: [group], editors: [], preferredTerminal: nil,
            preferences: .init(showWindowAtLaunch: true, notifyOnCrash: true, notifyOnStart: true), appVersion: "1"
        )
        let decoded = try SettingsBackup.decode(SettingsBackup.encode(archive))
        let outcome = SettingsBackup.apply(decoded, to: .init(), mode: .replace)
        XCTAssertEqual(outcome.apps.first?.color, .blue)
        XCTAssertEqual(outcome.groups.first?.color, .pink)
    }
}
