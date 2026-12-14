import XCTest
@testable import AppPlanter

/// 止める直前に、確かめたときと同じプロセスかを見直す（脅威モデル T12、SEC-09）。
final class ProcessStopCheckTests: XCTestCase {
    private let target = PortInfo(port: 3000, pid: 700, processGroupID: 700, processName: "node", commandLine: "next dev")

    func testSameProcessIsStillListening() {
        let ports = [PortInfo(port: 3000, pid: 700, processGroupID: 700, processName: "node", commandLine: "next dev")]
        XCTAssertTrue(ProcessStopCheck.isStillListening(target, in: ports))
    }

    /// PID が別のプロセスに再利用された。
    func testReusedPIDIsNotTheSameProcess() {
        let ports = [PortInfo(port: 3000, pid: 700, processGroupID: 700, processName: "postgres", commandLine: nil)]
        XCTAssertFalse(ProcessStopCheck.isStillListening(target, in: ports))
    }

    func testOtherPortOrGoneIsNotListening() {
        XCTAssertFalse(ProcessStopCheck.isStillListening(target, in: []))
        let ports = [
            PortInfo(port: 3001, pid: 700, processGroupID: 700, processName: "node", commandLine: "next dev"),
            PortInfo(port: 3000, pid: 701, processGroupID: 701, processName: "node", commandLine: "next dev"),
        ]
        XCTAssertFalse(ProcessStopCheck.isStillListening(target, in: ports))
    }

    /// AppPlanter が起動したアプリのポートは、アプリとして止める。シグナルを直接送ると、
    /// 親の npm や zsh が 0 以外で終わってクラッシュと知らされていた。
    func testPortOfAStartedAppIsStoppedAsTheApp() {
        let app = DevApp(name: "web", workingDirectory: "/p/web", shellCommand: "npm run dev")
        let owner = PortOwnerMatcher.RunningApp(id: app.id, name: app.name, pid: 690, detectedPort: 3000)
        XCTAssertEqual(ProcessStopCheck.owningApp(of: target, owner: owner, apps: [app])?.id, app.id)
        XCTAssertNil(ProcessStopCheck.owningApp(of: target, owner: nil, apps: [app]))
        // 登録から外れたアプリは、ふつうのプロセスとして扱う。
        XCTAssertNil(ProcessStopCheck.owningApp(of: target, owner: owner, apps: []))
    }
}

/// 実際のプロセスで確かめる。シグナルを送るのは、このテストが起動したプロセスだけ。
@MainActor
final class PortManagerStopTests: XCTestCase {
    private var launched: [Process] = []

    override func tearDown() async throws {
        for process in launched where process.isRunning { process.terminate() }
        launched = []
    }

    private func launch(_ path: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        launched.append(process)
        return process
    }

    private func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        XCTAssertEqual(bound, 0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(fd, $0, &length) }
        }
        return Int(UInt16(bigEndian: address.sin_port))
    }

    /// 一覧を取った後で PID が別のプロセスのものになった場合と同じ。何も送らず、そのプロセスは動き続ける。
    func testProcessThatIsNotListeningIsLeftAlone() async throws {
        let sleeper = try launch("/bin/sleep", ["30"])
        let stale = PortInfo(port: try freePort(), pid: Int(sleeper.processIdentifier), processGroupID: Int(sleeper.processIdentifier),
                             processName: "sleep", commandLine: nil)
        let manager = PortManager()

        let outcome = await manager.terminateProcess(stale)

        XCTAssertEqual(outcome, .noLongerListening)
        XCTAssertTrue(sleeper.isRunning)
        XCTAssertNotNil(manager.actionError)
    }

    func testSameListenerIsAskedToStop() async throws {
        let port = try freePort()
        let listener = try launch("/usr/bin/nc", ["-l", "127.0.0.1", String(port)])
        let pid = Int(listener.processIdentifier)
        var target: PortInfo?
        for _ in 0..<50 where target == nil {
            target = await Task.detached { PortManager.fetchListeningPorts() }.value.first { $0.pid == pid && $0.port == port }
            if target == nil { try await Task.sleep(for: .milliseconds(100)) }
        }
        let info = try XCTUnwrap(target, "nc did not start listening")
        let manager = PortManager()

        let outcome = await manager.terminateProcess(info)

        XCTAssertEqual(outcome, .requested)
        for _ in 0..<50 where listener.isRunning { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(listener.isRunning)
        XCTAssertNil(manager.actionError)
    }
}
