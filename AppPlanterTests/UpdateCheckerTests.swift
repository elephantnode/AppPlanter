import XCTest
@testable import AppPlanter

final class UpdateCheckPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testIsDueOncePerInterval() {
        XCTAssertTrue(UpdateCheckPolicy.isDue(lastCheck: nil, now: now))
        XCTAssertFalse(UpdateCheckPolicy.isDue(lastCheck: now.addingTimeInterval(-60 * 60), now: now))
        XCTAssertFalse(UpdateCheckPolicy.isDue(lastCheck: now.addingTimeInterval(-UpdateCheckPolicy.interval + 1), now: now))
        XCTAssertTrue(UpdateCheckPolicy.isDue(lastCheck: now.addingTimeInterval(-UpdateCheckPolicy.interval), now: now))
    }

    /// 時計が戻って前回の確認が未来になっても、確認しなくなることはない。
    func testClockMovedBackIsDue() {
        XCTAssertTrue(UpdateCheckPolicy.isDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }

    func testVersionComparison() {
        XCTAssertEqual(UpdateCheckPolicy.version(fromTag: "v1.0.1"), "1.0.1")
        XCTAssertEqual(UpdateCheckPolicy.version(fromTag: " 1.2 "), "1.2")
        XCTAssertTrue(UpdateCheckPolicy.isNewer("1.0.1", than: "1.0.0"))
        XCTAssertTrue(UpdateCheckPolicy.isNewer("1.10.0", than: "1.9.0"))
        XCTAssertFalse(UpdateCheckPolicy.isNewer("1.0.0", than: "1.0.0"))
        XCTAssertFalse(UpdateCheckPolicy.isNewer("0.9", than: "1.0.0"))
        XCTAssertFalse(UpdateCheckPolicy.isNewer("", than: "1.0.0"))
    }

    func testReleasePageMustBeGitHubOverHTTPS() {
        let page = URL(string: "https://github.com/elephantnode/AppPlanter/releases/tag/v1.0.1")!
        XCTAssertEqual(UpdateCheckPolicy.releasePage(page), page)
        XCTAssertNil(UpdateCheckPolicy.releasePage(URL(string: "http://github.com/x")!))
        XCTAssertNil(UpdateCheckPolicy.releasePage(URL(string: "https://example.com/x")!))
    }
}

@MainActor
final class UpdateCheckerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let page = URL(string: "https://github.com/elephantnode/AppPlanter/releases/tag/v1.0.1")!

    override func setUp() async throws {
        (suiteName, defaults) = TestDefaults.make("UpdateChecker")
    }

    override func tearDown() async throws {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
    }

    private func checker(tag: String, calls: Counter, fails: Bool = false) -> UpdateChecker {
        let page = self.page
        return UpdateChecker(defaults: defaults, currentVersion: "1.0.0") {
            calls.value += 1
            if fails { throw URLError(.notConnectedToInternet) }
            return .init(tag: tag, url: page)
        }
    }

    final class Counter: @unchecked Sendable { var value = 0 }

    func testFindsNewerVersionAndWaitsADay() async {
        let calls = Counter()
        let checker = checker(tag: "v1.0.1", calls: calls)

        let checked = await checker.checkIfDue(now: now)
        XCTAssertTrue(checked)
        XCTAssertEqual(checker.availableUpdate?.version, "1.0.1")
        XCTAssertEqual(checker.availableUpdate?.url, page)

        // 1 時間後の確認では通信しない。
        let again = await checker.checkIfDue(now: now.addingTimeInterval(3600))
        XCTAssertFalse(again)
        XCTAssertEqual(calls.value, 1)

        let nextDay = await checker.checkIfDue(now: now.addingTimeInterval(UpdateCheckPolicy.interval))
        XCTAssertTrue(nextDay)
        XCTAssertEqual(calls.value, 2)
    }

    func testSameVersionIsUpToDate() async {
        let checker = checker(tag: "v1.0.0", calls: Counter())
        await checker.checkIfDue(now: now)
        XCTAssertEqual(checker.status, .upToDate(current: "1.0.0"))
        XCTAssertNil(checker.availableUpdate)
    }

    /// 失敗したら記録せず、次の機会にまた試す。
    func testFailureIsRetriedAtTheNextTick() async {
        let calls = Counter()
        let checker = checker(tag: "v1.0.1", calls: calls, fails: true)
        await checker.checkIfDue(now: now)
        XCTAssertNil(checker.availableUpdate)
        XCTAssertNil(defaults.object(forKey: UpdateChecker.lastCheckKey))

        let retried = await checker.checkIfDue(now: now.addingTimeInterval(3600))
        XCTAssertTrue(retried)
        XCTAssertEqual(calls.value, 2)
    }

    /// GitHub 以外のページを指すリリースは知らせない。
    func testReleaseOutsideGitHubIsNotOffered() async {
        let checker = UpdateChecker(defaults: defaults, currentVersion: "1.0.0") {
            .init(tag: "v9.0.0", url: URL(string: "https://example.com/AppPlanter.dmg")!)
        }
        await checker.checkIfDue(now: now)
        XCTAssertNil(checker.availableUpdate)
    }

    func testBackupCarriesTheSetting() throws {
        let original = SettingsArchive.Preferences(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true, checkForUpdatesAutomatically: false)
        let decoded = try JSONDecoder().decode(SettingsArchive.Preferences.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded.checkForUpdatesAutomatically, false)
        XCTAssertNil(try JSONDecoder().decode(SettingsArchive.Preferences.self, from: Data("{}".utf8)).checkForUpdatesAutomatically)
    }
}
