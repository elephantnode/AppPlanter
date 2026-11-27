import XCTest
@testable import AppPlanter

final class HostsReconcilerTests: XCTestCase {

    private let app = HostsEntry(address: "127.0.0.1", hostname: "app.test")
    private let other = HostsEntry(address: "127.0.0.1", hostname: "other.test")

    private func file(with entries: [HostsEntry]) throws -> String {
        try HostsFileDocument.replacingManagedBlock(in: HostsFileDocumentTests.fixture, with: entries)
    }

    func testNothingDesiredAndNoBlockIsInSync() {
        XCTAssertEqual(HostsReconciler.status(desired: [], fileText: HostsFileDocumentTests.fixture), .inSync)
    }

    /// 並び順が違っても中身が同じなら一致とみなす。
    func testMatchingBlockIsInSync() throws {
        XCTAssertEqual(HostsReconciler.status(desired: [other, app], fileText: try file(with: [app, other])), .inSync)
    }

    func testReportsMissingAndUnexpected() throws {
        let status = HostsReconciler.status(desired: [app], fileText: try file(with: [other]))
        XCTAssertEqual(status, .outOfSync(missing: [app], unexpected: [other]))
    }

    /// 設定が空でも区画に行が残っていれば不一致（前回の解除が中断した場合など）。
    func testLeftoverBlockIsOutOfSync() throws {
        XCTAssertEqual(
            HostsReconciler.status(desired: [], fileText: try file(with: [app])),
            .outOfSync(missing: [], unexpected: [app])
        )
    }

    /// 区画外の手書き行は照合の対象外。
    func testIgnoresUnmanagedLines() {
        XCTAssertEqual(
            HostsReconciler.status(desired: [], fileText: HostsFileDocumentTests.fixture + "\n127.0.0.1 app.test\n"),
            .inSync
        )
    }

    func testBrokenMarkers() {
        XCTAssertEqual(
            HostsReconciler.status(desired: [app], fileText: HostsFileDocument.beginMarker + "\n"),
            .brokenMarkers(.missingEnd)
        )
    }
}
