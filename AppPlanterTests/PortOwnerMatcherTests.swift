import XCTest
@testable import AppPlanter

final class PortOwnerMatcherTests: XCTestCase {
    private func makePort(port: Int, pid: Int, groupID: Int, name: String = "node") -> PortInfo {
        PortInfo(
            port: port,
            pid: pid,
            processGroupID: groupID,
            processName: name,
            commandLine: nil
        )
    }

    private func makeApp(name: String, pid: Int, detectedPort: Int? = nil) -> PortOwnerMatcher.RunningApp {
        PortOwnerMatcher.RunningApp(id: UUID(), name: name, pid: pid, detectedPort: detectedPort)
    }

    // MARK: - owner(of:in:)

    /// npm run dev のように孫プロセスが LISTEN していても、
    /// プロセスグループ ID は起動時の PID のままなので持ち主が分かる。
    func testMatchesByProcessGroupWhenChildIsListening() {
        let app = makeApp(name: "My Site", pid: 500)
        let port = makePort(port: 3000, pid: 812, groupID: 500)

        XCTAssertEqual(PortOwnerMatcher.owner(of: port, in: [app]), app)
    }

    /// zsh がそのまま exec した場合は PID 自体が一致する。
    func testMatchesByProcessIdentifier() {
        let app = makeApp(name: "API", pid: 500)
        let port = makePort(port: 8080, pid: 500, groupID: 500)

        XCTAssertEqual(PortOwnerMatcher.owner(of: port, in: [app]), app)
    }

    /// プロセスグループが切れていても、検出済み URL のポートで拾える。
    func testFallsBackToDetectedPort() {
        let app = makeApp(name: "Docker App", pid: 500, detectedPort: 5173)
        let port = makePort(port: 5173, pid: 900, groupID: 900)

        XCTAssertEqual(PortOwnerMatcher.owner(of: port, in: [app]), app)
    }

    /// 無関係のプロセスに登録アプリの名前を付けてはいけない。
    func testReturnsNilForUnrelatedProcess() {
        let app = makeApp(name: "My Site", pid: 500, detectedPort: 3000)
        let port = makePort(port: 7000, pid: 640, groupID: 640, name: "ControlCenter")

        XCTAssertNil(PortOwnerMatcher.owner(of: port, in: [app]))
    }

    /// PID 一致はポート一致より優先される。
    func testProcessGroupWinsOverDetectedPort() {
        let byGroup = makeApp(name: "By Group", pid: 500)
        let byPort = makeApp(name: "By Port", pid: 700, detectedPort: 3000)
        let port = makePort(port: 3000, pid: 812, groupID: 500)

        XCTAssertEqual(PortOwnerMatcher.owner(of: port, in: [byPort, byGroup]), byGroup)
    }

    // MARK: - owners(of:in:)

    func testOwnersMapsOnlyMatchedPorts() {
        let app = makeApp(name: "My Site", pid: 500)
        let mine = makePort(port: 3000, pid: 812, groupID: 500)
        let other = makePort(port: 7000, pid: 640, groupID: 640, name: "ControlCenter")

        let owners = PortOwnerMatcher.owners(of: [mine, other], in: [app])

        XCTAssertEqual(owners[mine.id], app)
        XCTAssertNil(owners[other.id] ?? nil)
    }

    func testOwnersIsEmptyWhenNothingIsRunning() {
        let port = makePort(port: 3000, pid: 812, groupID: 500)

        XCTAssertTrue(PortOwnerMatcher.owners(of: [port], in: []).isEmpty)
    }

    // MARK: - port(fromURLString:)

    func testParsesExplicitPort() {
        XCTAssertEqual(PortOwnerMatcher.port(fromURLString: "http://localhost:3000"), 3000)
        XCTAssertEqual(PortOwnerMatcher.port(fromURLString: "https://127.0.0.1:8443/path"), 8443)
    }

    func testFallsBackToSchemeDefaultPort() {
        XCTAssertEqual(PortOwnerMatcher.port(fromURLString: "http://localhost"), 80)
        XCTAssertEqual(PortOwnerMatcher.port(fromURLString: "https://localhost"), 443)
    }

    func testReturnsNilForUnusableURL() {
        XCTAssertNil(PortOwnerMatcher.port(fromURLString: nil))
        XCTAssertNil(PortOwnerMatcher.port(fromURLString: "not a url at all"))
    }
}
