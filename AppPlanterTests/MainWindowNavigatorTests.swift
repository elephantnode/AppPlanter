import XCTest
@testable import AppPlanter

@MainActor
final class MainWindowNavigatorTests: XCTestCase {
    func testShowSettingsRequestsSettingsTabAndKeepsPaneByDefault() {
        let navigator = MainWindowNavigator()
        navigator.showSettings()
        XCTAssertEqual(navigator.requestedTab, .settings)
        XCTAssertNil(navigator.takeSettingsPane())
    }

    func testRequestedPaneIsTakenOnce() {
        let navigator = MainWindowNavigator()
        navigator.showSettings(.backup)
        XCTAssertEqual(navigator.takeSettingsPane(), .backup)
        XCTAssertNil(navigator.takeSettingsPane())
    }

    func testLaterRequestReplacesPane() {
        let navigator = MainWindowNavigator()
        navigator.showSettings(.backup)
        navigator.showSettings()
        XCTAssertNil(navigator.takeSettingsPane())
    }

    /// 設定はアイコン列の下端に置き、⌘1〜⌘5 の並びには入れない。
    func testSettingsIsNotAPrimaryTab() {
        XCTAssertEqual(MainTab.primary, [.apps, .editors, .logs, .ports, .hosts])
        XCTAssertTrue(MainTab.primary.allSatisfy { $0.shortcut != nil })
        XCTAssertNil(MainTab.settings.shortcut)
    }
}
