import XCTest
@testable import AppPlanter

final class SingleInstancePolicyTests: XCTestCase {

    private let early = Date(timeIntervalSince1970: 1_000)
    private let late = Date(timeIntervalSince1970: 2_000)

    func testAloneKeepsRunning() {
        let own = SingleInstancePolicy.Instance(pid: 100, startDate: early)
        XCTAssertNil(SingleInstancePolicy.instanceToDeferTo(own: own, others: []))
    }

    func testLaterLaunchDefersToEarlierOne() {
        let own = SingleInstancePolicy.Instance(pid: 200, startDate: late)
        let other = SingleInstancePolicy.Instance(pid: 100, startDate: early)
        XCTAssertEqual(SingleInstancePolicy.instanceToDeferTo(own: own, others: [other]), other)
    }

    func testEarlierLaunchKeepsRunning() {
        // 先に動いていた方は、後から開かれた方があっても終了しない
        let own = SingleInstancePolicy.Instance(pid: 100, startDate: early)
        let other = SingleInstancePolicy.Instance(pid: 200, startDate: late)
        XCTAssertNil(SingleInstancePolicy.instanceToDeferTo(own: own, others: [other]))
    }

    func testStartDateWinsOverPID() {
        // pid は一巡して小さくなりうるので、時刻が取れれば時刻で比べる
        let own = SingleInstancePolicy.Instance(pid: 100, startDate: late)
        let other = SingleInstancePolicy.Instance(pid: 900, startDate: early)
        XCTAssertEqual(SingleInstancePolicy.instanceToDeferTo(own: own, others: [other]), other)
    }

    func testSimultaneousLaunchKeepsExactlyOne() {
        let a = SingleInstancePolicy.Instance(pid: 100, startDate: early)
        let b = SingleInstancePolicy.Instance(pid: 200, startDate: early)
        XCTAssertNil(SingleInstancePolicy.instanceToDeferTo(own: a, others: [b]))
        XCTAssertEqual(SingleInstancePolicy.instanceToDeferTo(own: b, others: [a]), a)
    }

    func testMissingStartDateFallsBackToPID() {
        let a = SingleInstancePolicy.Instance(pid: 100, startDate: nil)
        let b = SingleInstancePolicy.Instance(pid: 200, startDate: late)
        XCTAssertNil(SingleInstancePolicy.instanceToDeferTo(own: a, others: [b]))
        XCTAssertEqual(SingleInstancePolicy.instanceToDeferTo(own: b, others: [a]), a)
    }

    func testDefersToTheEarliestOfSeveral() {
        let own = SingleInstancePolicy.Instance(pid: 300, startDate: Date(timeIntervalSince1970: 3_000))
        let first = SingleInstancePolicy.Instance(pid: 100, startDate: early)
        let second = SingleInstancePolicy.Instance(pid: 200, startDate: late)
        XCTAssertEqual(SingleInstancePolicy.instanceToDeferTo(own: own, others: [second, first]), first)
    }

    func testOwnEntryInOthersIsIgnored() {
        let own = SingleInstancePolicy.Instance(pid: 100, startDate: early)
        XCTAssertNil(SingleInstancePolicy.instanceToDeferTo(own: own, others: [own]))
    }

    func testStartDateOfThisProcessIsInThePast() throws {
        let date = try XCTUnwrap(SingleInstancePolicy.startDate(of: ProcessInfo.processInfo.processIdentifier))
        XCTAssertLessThanOrEqual(date, Date())
        XCTAssertGreaterThan(date, Date().addingTimeInterval(-24 * 60 * 60))
    }
}
