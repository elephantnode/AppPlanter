import XCTest
@testable import AppPlanter

final class StrayServerFinderTests: XCTestCase {

    private let identity: (String) -> String = { $0 }
    private let web = DevApp(name: "web", workingDirectory: "/work/web", shellCommand: "npm run dev")
    private let admin = DevApp(name: "admin", workingDirectory: "/work/web/admin", shellCommand: "npm run dev")
    private let home = DevApp(name: "home", workingDirectory: "/Users/me", shellCommand: "x")

    private func port(_ number: Int, pid: Int, group: Int? = nil) -> PortInfo {
        PortInfo(port: number, pid: pid, processGroupID: group ?? pid, processName: "node", commandLine: "node server.js")
    }

    private func find(_ ports: [PortInfo], _ cwd: [Int: String], owners: [PortOwnerMatcher.RunningApp] = []) -> [StrayServer] {
        StrayServerFinder.find(ports: ports, workingDirectories: cwd, apps: [web, admin, home], owners: owners,
                               home: "/Users/me", resolve: identity)
    }

    func testFindsServersInRegisteredFolders() {
        let strays = find([port(3000, pid: 10), port(4000, pid: 11)], [10: "/work/web", 11: "/work/web/admin/src"])
        XCTAssertEqual(strays.map(\.appName), ["web", "admin"])
        XCTAssertEqual(strays.first?.workingDirectory, "/work/web")
    }

    func testSkipsServersAppPlanterStarted() {
        let owners = [PortOwnerMatcher.RunningApp(id: web.id, name: "web", pid: 20, detectedPort: nil)]
        XCTAssertTrue(find([port(3000, pid: 21, group: 20)], [21: "/work/web"], owners: owners).isEmpty)
    }

    func testSkipsOtherFoldersUnknownCwdAndHome() {
        XCTAssertTrue(find([port(3000, pid: 30)], [30: "/somewhere/else"]).isEmpty)
        XCTAssertTrue(find([port(3000, pid: 31)], [:]).isEmpty)
        // ホームそのものを作業フォルダにしたアプリには当てはめない。
        XCTAssertTrue(find([port(3000, pid: 32)], [32: "/Users/me/Downloads"]).isEmpty)
    }

    func testOneEntryPerProcessAndPort() {
        let strays = find([port(3000, pid: 40), port(3000, pid: 40)], [40: "/work/web"])
        XCTAssertEqual(strays.count, 1)
    }
}

final class ProcessWorkingDirectoryTests: XCTestCase {

    func testReadsOwnWorkingDirectory() throws {
        let cwd = try XCTUnwrap(ProcessWorkingDirectory.path(pid: Int(ProcessInfo.processInfo.processIdentifier)))
        XCTAssertEqual(AgentAppMatcher.resolvedPath(cwd), AgentAppMatcher.resolvedPath(FileManager.default.currentDirectoryPath))
    }

    func testUnknownProcess() {
        XCTAssertNil(ProcessWorkingDirectory.path(pid: 0))
        XCTAssertNil(ProcessWorkingDirectory.path(pid: 999_999))
    }
}

final class AgentStrayToolTests: XCTestCase {

    func testListStrayServersAndPortsMarkStrays() throws {
        let app = DevApp(name: "web", workingDirectory: "/work/web", shellCommand: "npm run dev")
        let snapshot = AgentSnapshot(
            apps: [AgentSnapshot.App(app: app, groupName: nil, isRunning: false, pid: nil, lastOutcome: nil, url: nil,
                                     detectedURL: nil, domains: [], usesHTTPS: false, logFile: nil, runStart: nil)],
            hosts: .empty, hostsFileStatus: .inSync, appVersion: "1.4.0",
            accessEnabled: true, logAccessEnabled: false, termsAccepted: true
        )
        let ports = [PortInfo(port: 3000, pid: 50, processGroupID: 50, processName: "node", commandLine: "next dev")]
        let strays = try XCTUnwrap(AgentRequestHandler.handle(AgentRequest(id: 1, method: .listStrayServers), snapshot: snapshot,
                                                              ports: { ports }, workingDirectories: { _ in [50: "/work/web"] }).result)
            .decoded(as: [AgentStrayServer].self)
        XCTAssertEqual(strays.map(\.appName), ["web"])
        let listed = try XCTUnwrap(AgentRequestHandler.handle(AgentRequest(id: 2, method: .listPorts), snapshot: snapshot,
                                                              ports: { ports }, workingDirectories: { _ in [50: "/work/web"] }).result)
            .decoded(as: [AgentPort].self)
        XCTAssertEqual(listed.first?.strayAppName, "web")
        XCTAssertNil(listed.first?.appName)
    }
}
