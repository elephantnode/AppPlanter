import XCTest
import ServiceManagement
@testable import AppPlanter

final class LoginItemStateTests: XCTestCase {

    func testStatusMapping() {
        XCTAssertEqual(LoginItemState(.enabled), .on)
        XCTAssertEqual(LoginItemState(.requiresApproval), .needsApproval)
        XCTAssertEqual(LoginItemState(.notRegistered), .off)
        XCTAssertEqual(LoginItemState(.notFound), .off)
    }

    func testApprovalPendingStillCountsAsRegistered() {
        // スイッチは ON に見せ、「すべての変更を元に戻す」やバックアップでも登録があるものとして扱う。
        XCTAssertTrue(LoginItemState.needsApproval.isRegistered)
        XCTAssertTrue(LoginItemState.on.isRegistered)
        XCTAssertFalse(LoginItemState.off.isRegistered)
    }
}
