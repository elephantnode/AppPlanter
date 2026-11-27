import XCTest
@testable import AppPlanter

final class QuickSwitcherAppearanceTests: XCTestCase {
    func testMonogram() {
        XCTAssertEqual(QuickSwitcherAppearance.monogram("AppPlanter"), "AP")
        XCTAssertEqual(QuickSwitcherAppearance.monogram("wp-tether"), "WT")
        XCTAssertEqual(QuickSwitcherAppearance.monogram("docs"), "D")
        XCTAssertEqual(QuickSwitcherAppearance.monogram("開発サイト"), "開")
        XCTAssertEqual(QuickSwitcherAppearance.monogram("API / 開発"), "A")
        XCTAssertEqual(QuickSwitcherAppearance.monogram("  ---  "), "?")
        XCTAssertEqual(QuickSwitcherAppearance.monogram(""), "?")
    }

    func testAppHueIsStable() {
        let id = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        XCTAssertEqual(QuickSwitcherAppearance.automaticColor(for: id), .purple)
    }

    func testGroupsUseDistinctHuesAndUnknownIsNeutral() {
        let groups = (0..<ItemColor.automatic.count).map { AppGroup(name: "\($0)") }
        let hues = groups.map { QuickSwitcherAppearance.groupHue($0.id, in: groups) }
        XCTAssertEqual(Set(hues.map(\.top)).count, groups.count)
        XCTAssertEqual(QuickSwitcherAppearance.groupHue(UUID(), in: groups), QuickSwitcherAppearance.neutral)
    }

    func testMagnificationPeaksAtSelection() {
        XCTAssertGreaterThan(QuickSwitcherAppearance.magnification(distance: 0), QuickSwitcherAppearance.magnification(distance: 1))
        XCTAssertGreaterThan(QuickSwitcherAppearance.magnification(distance: 1), QuickSwitcherAppearance.magnification(distance: 5))
    }

    func testEntranceDelayIsCapped() {
        XCTAssertEqual(QuickSwitcherAppearance.entranceDelay(index: 4, selected: 4), 0)
        XCTAssertEqual(QuickSwitcherAppearance.entranceDelay(index: 99, selected: 0), QuickSwitcherAppearance.entranceDelay(index: 6, selected: 0))
    }

    func testChosenColorWins() {
        var app = DevApp(name: "a", workingDirectory: "/", shellCommand: "")
        app.color = .orange
        XCTAssertEqual(QuickSwitcherAppearance.appHue(app), ItemColor.orange.hue)
        let groups = [AppGroup(name: "a"), AppGroup(name: "b", color: .pink)]
        XCTAssertEqual(QuickSwitcherAppearance.groupHue(groups[1].id, in: groups), ItemColor.pink.hue)
        XCTAssertEqual(QuickSwitcherAppearance.groupHue(groups[0].id, in: groups), ItemColor.automatic[0].hue)
    }
}
