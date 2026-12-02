import XCTest
@testable import AppPlanter

final class AgentLaunchLedgerTests: XCTestCase {

    private let web = UUID()
    private let api = UUID()
    private let session = UUID()
    private let cli = UUID()

    func testStartedByOnlyWhileTheSameRunContinues() {
        var ledger = AgentLaunchLedger()
        ledger.record(app: web, connection: session, client: "claude-code", isSession: true, pid: 100)
        XCTAssertEqual(ledger.startedBy(app: web, currentPID: 100), "claude-code")
        // 人が起動し直した（pid が変わった）、または止まった。
        XCTAssertNil(ledger.startedBy(app: web, currentPID: 200))
        XCTAssertNil(ledger.startedBy(app: web, currentPID: nil))
        XCTAssertNil(ledger.startedBy(app: api, currentPID: 100))
    }

    func testOnlyTheSameMCPConnectionAndRunAreStopped() {
        var ledger = AgentLaunchLedger()
        ledger.record(app: web, connection: session, client: "claude-code", isSession: true, pid: 100)
        ledger.record(app: api, connection: session, client: "claude-code", isSession: true, pid: 101)
        // api は人が起動し直したので止めない。
        XCTAssertEqual(ledger.appsToStop(afterDisconnecting: session, currentPIDs: [web: 100, api: 999]), [web])
        // ほかの接続が切れても止めない。
        XCTAssertEqual(ledger.appsToStop(afterDisconnecting: UUID(), currentPIDs: [web: 100, api: 101]), [])
    }

    func testCLIConnectionsAreNeverStopped() {
        var ledger = AgentLaunchLedger()
        ledger.record(app: web, connection: cli, client: "appplanter-agent CLI", isSession: false, pid: 100)
        XCTAssertEqual(ledger.appsToStop(afterDisconnecting: cli, currentPIDs: [web: 100]), [])
        XCTAssertEqual(ledger.startedBy(app: web, currentPID: 100), "appplanter-agent CLI")
    }

    func testForgetDropsOnlyThatConnection() {
        var ledger = AgentLaunchLedger()
        ledger.record(app: web, connection: session, client: "a", isSession: true, pid: 1)
        ledger.record(app: api, connection: cli, client: "b", isSession: false, pid: 2)
        ledger.forget(connection: session)
        XCTAssertNil(ledger.launches[web])
        XCTAssertNotNil(ledger.launches[api])
    }

    func testRecordingAgainReplacesTheEarlierRun() {
        var ledger = AgentLaunchLedger()
        ledger.record(app: web, connection: session, client: "a", isSession: true, pid: 1)
        ledger.record(app: web, connection: cli, client: "b", isSession: false, pid: 2)
        XCTAssertEqual(ledger.startedBy(app: web, currentPID: 2), "b")
        XCTAssertEqual(ledger.appsToStop(afterDisconnecting: session, currentPIDs: [web: 2]), [])
    }
}
