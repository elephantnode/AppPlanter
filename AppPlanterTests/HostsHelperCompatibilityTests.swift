import XCTest
@testable import AppPlanter

final class HostsHelperCompatibilityTests: XCTestCase {

    func testSameVersionIsCurrent() {
        XCTAssertEqual(HostsHelperCompatibility.check(reported: 2, expected: 2), .current)
        XCTAssertEqual(HostsHelperCompatibility.check(reported: HostsHelperConstants.protocolVersion), .current)
    }

    /// 古いヘルパーも、アプリを古い版に戻した場合の新しいヘルパーも、入れ替えの対象。
    func testDifferentVersionIsMismatched() {
        XCTAssertEqual(HostsHelperCompatibility.check(reported: 1, expected: 2), .mismatched(reported: 1))
        XCTAssertEqual(HostsHelperCompatibility.check(reported: 3, expected: 2), .mismatched(reported: 3))
    }

    /// 登録されているのに答えない（置き換えたアプリが、古いプロセスの署名を確かめられない）も入れ替えの対象。
    func testNoReplyIsUnreachableAndNeedsUpdate() {
        XCTAssertEqual(HostsHelperCompatibility.check(reported: nil, expected: 2), .unreachable)
        XCTAssertTrue(HostsHelperCompatibility.unreachable.needsUpdate)
        XCTAssertTrue(HostsHelperCompatibility.mismatched(reported: 1).needsUpdate)
        XCTAssertFalse(HostsHelperCompatibility.current.needsUpdate)
        // まだ問い合わせていないうちは案内しない。
        XCTAssertFalse(HostsHelperCompatibility.unknown.needsUpdate)
    }

    /// 終了しない版 1 のヘルパーを見分けるため、版は 2 以上でなければならない。
    func testCurrentVersionIdentifiesHelpersThatNeverExit() {
        XCTAssertGreaterThanOrEqual(HostsHelperConstants.protocolVersion, 2)
        XCTAssertGreaterThan(HostsHelperConstants.idleExitSeconds, 0)
    }
}
