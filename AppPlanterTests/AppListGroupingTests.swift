import XCTest
@testable import AppPlanter

final class AppListGroupingTests: XCTestCase {

    private func makeApp(_ name: String, groupID: UUID? = nil) -> DevApp {
        DevApp(name: name, workingDirectory: "/tmp/\(name)", shellCommand: "npm run dev", groupID: groupID)
    }

    // MARK: - AppListGrouping

    /// グループを隠すと中のアプリは出ない。各アプリの設定は書き換えないので、戻せば元どおり。
    func testMenuBarAppsRespectGroupAndAppSettings() {
        var hiddenGroup = AppGroup(name: "hidden", showsInMenuBar: false)
        let shownGroup = AppGroup(name: "shown")
        let inHidden = makeApp("inHidden", groupID: hiddenGroup.id)
        var hiddenApp = makeApp("hiddenApp", groupID: shownGroup.id)
        hiddenApp.showsInMenuBar = false
        let inShown = makeApp("inShown", groupID: shownGroup.id)
        let ungrouped = makeApp("ungrouped")
        // 実在しないグループを指すアプリは未分類扱いで、グループの設定に左右されない。
        let orphan = makeApp("orphan", groupID: UUID())
        let apps = [inHidden, hiddenApp, inShown, ungrouped, orphan]

        XCTAssertEqual(
            AppListGrouping.menuBarApps(apps: apps, groups: [hiddenGroup, shownGroup]).map(\.name),
            ["inShown", "ungrouped", "orphan"]
        )

        hiddenGroup.showsInMenuBar = true
        XCTAssertEqual(
            AppListGrouping.menuBarApps(apps: apps, groups: [hiddenGroup, shownGroup]).map(\.name),
            ["inHidden", "inShown", "ungrouped", "orphan"]
        )
    }

    /// 古いデータには showsInMenuBar が無い。表示するものとして読み、往復で保たれる。
    func testGroupShowsInMenuBarDecodesAndRoundTrips() throws {
        let id = UUID()
        let old = try JSONDecoder().decode(AppGroup.self, from: Data(#"{"id":"\#(id.uuidString)","name":"Core"}"#.utf8))
        XCTAssertTrue(old.showsInMenuBar)

        let hidden = AppGroup(name: "Core", showsInMenuBar: false)
        let decoded = try JSONDecoder().decode(AppGroup.self, from: JSONEncoder().encode(hidden))
        XCTAssertFalse(decoded.showsInMenuBar)
        XCTAssertEqual(decoded.id, hidden.id)
    }

    func testSectionsFollowGroupOrderWithUngroupedLast() {
        let frontend = AppGroup(name: "frontend")
        let backend = AppGroup(name: "backend")
        let web = makeApp("web", groupID: frontend.id)
        let api = makeApp("api", groupID: backend.id)
        let scratch = makeApp("scratch")

        let sections = AppListGrouping.sections(
            apps: [scratch, api, web],
            groups: [frontend, backend]
        )

        XCTAssertEqual(sections.map(\.name), ["frontend", "backend", nil])
        XCTAssertEqual(sections[0].apps.map(\.name), ["web"])
        XCTAssertEqual(sections[1].apps.map(\.name), ["api"])
        XCTAssertEqual(sections[2].apps.map(\.name), ["scratch"])
    }

    func testUngroupedSectionIsOmittedWhenEmpty() {
        let frontend = AppGroup(name: "frontend")

        let sections = AppListGrouping.sections(
            apps: [makeApp("web", groupID: frontend.id)],
            groups: [frontend]
        )

        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections.first?.id, frontend.id)
    }

    func testEmptyGroupsAreKeptOrDroppedByFlag() {
        let empty = AppGroup(name: "empty")

        XCTAssertEqual(
            AppListGrouping.sections(apps: [], groups: [empty]).count,
            1
        )
        XCTAssertEqual(
            AppListGrouping.sections(apps: [], groups: [empty], includingEmptyGroups: false).count,
            0
        )
    }

    /// 2 つのストアの保存の間で落ちた場合への保険。
    func testAppPointingAtAMissingGroupFallsIntoUngrouped() {
        let sections = AppListGrouping.sections(
            apps: [makeApp("web", groupID: UUID())],
            groups: [AppGroup(name: "frontend")]
        )

        XCTAssertNil(sections.last?.group)
        XCTAssertEqual(sections.last?.apps.map(\.name), ["web"])
    }

    func testMembersKeepTheOrderOfTheAppsArray() {
        let group = AppGroup(name: "frontend")
        let a = makeApp("a", groupID: group.id)
        let b = makeApp("b", groupID: group.id)

        let sections = AppListGrouping.sections(apps: [b, a], groups: [group])

        XCTAssertEqual(sections.first?.apps.map(\.name), ["b", "a"])
    }

    // MARK: - AppListSelection

    func testSelectionAllReturnsEverythingInAppsOrder() {
        let group = AppGroup(name: "frontend")
        let a = makeApp("a", groupID: group.id)
        let b = makeApp("b")

        XCTAssertEqual(
            AppListGrouping.apps(in: .all, apps: [b, a], groups: [group]).map(\.name),
            ["b", "a"]
        )
    }

    func testSelectionGroupReturnsOnlyThatGroup() {
        let frontend = AppGroup(name: "frontend")
        let backend = AppGroup(name: "backend")
        let web = makeApp("web", groupID: frontend.id)
        let api = makeApp("api", groupID: backend.id)

        XCTAssertEqual(
            AppListGrouping.apps(in: .group(frontend.id), apps: [web, api], groups: [frontend, backend]).map(\.name),
            ["web"]
        )
    }

    /// 未分類は groupID が nil のものと、実在しないグループを指すものの両方。
    func testSelectionUngroupedIncludesDanglingGroupIDs() {
        let frontend = AppGroup(name: "frontend")
        let plain = makeApp("plain")
        let dangling = makeApp("dangling", groupID: UUID())
        let member = makeApp("member", groupID: frontend.id)

        XCTAssertEqual(
            AppListGrouping.apps(in: .ungrouped, apps: [plain, dangling, member], groups: [frontend]).map(\.name),
            ["plain", "dangling"]
        )
    }

    func testResolvedSelectionFallsBackToAllWhenTheGroupIsGone() {
        let frontend = AppGroup(name: "frontend")

        XCTAssertEqual(
            AppListGrouping.resolvedSelection(.group(frontend.id), groups: [frontend]),
            .group(frontend.id)
        )
        XCTAssertEqual(
            AppListGrouping.resolvedSelection(.group(frontend.id), groups: []),
            .all
        )
        XCTAssertEqual(AppListGrouping.resolvedSelection(.ungrouped, groups: []), .ungrouped)
        XCTAssertEqual(AppListGrouping.resolvedSelection(.all, groups: []), .all)
    }

    // MARK: - AppOrdering

    func testMovingReordersOnlySectionMembers() {
        let a = makeApp("a")
        let b = makeApp("b")
        let c = makeApp("c")
        let d = makeApp("d")
        // apps 配列上は a, b, c, d。セクションは a と c だけ。
        let apps = [a, b, c, d]

        let moved = AppOrdering.moving(apps, from: IndexSet(integer: 1), to: 0, within: [a.id, c.id])

        // セクション内で c が a より前に来る。b と d の絶対位置は変わらない。
        XCTAssertEqual(moved.map(\.name), ["c", "b", "a", "d"])
    }

    func testMovingBailsOutOnStaleSectionIDs() {
        let a = makeApp("a")
        let b = makeApp("b")
        let apps = [a, b]

        // すでに削除されたアプリの ID が混ざっている。
        let moved = AppOrdering.moving(apps, from: IndexSet(integer: 0), to: 2, within: [a.id, UUID()])

        XCTAssertEqual(moved, apps)
    }

    func testMovingBailsOutOnOutOfRangeOffsets() {
        let a = makeApp("a")
        let b = makeApp("b")
        let apps = [a, b]

        XCTAssertEqual(
            AppOrdering.moving(apps, from: IndexSet(integer: 5), to: 0, within: [a.id, b.id]),
            apps
        )
        XCTAssertEqual(
            AppOrdering.moving(apps, from: IndexSet(integer: 0), to: 9, within: [a.id, b.id]),
            apps
        )
    }
}
