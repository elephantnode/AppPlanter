import XCTest
@testable import AppPlanter

final class AgentRequestHandlerTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AgentHandler-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let web = DevApp(name: "web", workingDirectory: "/work/web", shellCommand: "npm run dev")
    private let api = DevApp(name: "api", workingDirectory: "/work/api", shellCommand: "uvicorn main:app")

    private func snapshot(access: Bool = true, logs: Bool = true, terms: Bool = true) -> AgentSnapshot {
        let runStart = Date(timeIntervalSince1970: 1_800_000_000)
        return AgentSnapshot(
            apps: [
                AgentSnapshot.App(app: web, groupName: "Shop", isRunning: true, pid: 4242, lastOutcome: nil,
                                  url: "https://web.test", detectedURL: "http://localhost:3000",
                                  domains: ["web.test"], usesHTTPS: true,
                                  logFile: directory.appendingPathComponent("web.log"), runStart: runStart),
                AgentSnapshot.App(app: api, groupName: nil, isRunning: false, pid: nil, lastOutcome: .crashed(exitCode: 1),
                                  url: nil, detectedURL: nil, domains: [], usesHTTPS: false,
                                  logFile: directory.appendingPathComponent("api.log"), runStart: nil),
            ],
            hosts: .empty,
            hostsFileStatus: .inSync,
            appVersion: "1.1.0",
            accessEnabled: access,
            logAccessEnabled: logs,
            termsAccepted: terms
        )
    }

    private func call(_ method: AgentMethod, _ params: [String: JSONValue] = [:],
                      snapshot: AgentSnapshot? = nil, ports: [PortInfo] = []) -> AgentResponse {
        AgentRequestHandler.handle(AgentRequest(id: 7, method: method, params: params),
                                   snapshot: snapshot ?? self.snapshot(), ports: { ports })
    }

    func testListAppsHidesCommands() throws {
        let response = call(.listApps)
        XCTAssertEqual(response.id, 7)
        let apps = try XCTUnwrap(response.result).decoded(as: [AgentApp].self)
        XCTAssertEqual(apps.map(\.name), ["web", "api"])
        XCTAssertEqual(apps[0].status.kind, .running)
        XCTAssertEqual(apps[0].pid, 4242)
        XCTAssertEqual(apps[0].url, "https://web.test")
        XCTAssertEqual(apps[1].status, AgentAppStatus(kind: .crashed, exitCode: 1))
        XCTAssertTrue(apps.allSatisfy { $0.command == nil })
    }

    func testGetAppIncludesCommand() throws {
        let app = try XCTUnwrap(call(.getApp, ["app": .string("API")]).result).decoded(as: AgentApp.self)
        XCTAssertEqual(app.command, "uvicorn main:app")
        XCTAssertEqual(call(.getApp, ["app": .string("nope")]).error?.code, .unknownApp)
        XCTAssertEqual(call(.getApp).error?.code, .badRequest)
    }

    func testFindAppForPath() throws {
        let found = try XCTUnwrap(call(.findAppForPath, ["path": .string("/work/web/src/app.tsx")]).result)
            .decoded(as: AgentFindResult.self)
        XCTAssertEqual(found.app?.name, "web")
        let missing = try XCTUnwrap(call(.findAppForPath, ["path": .string("/elsewhere")]).result)
            .decoded(as: AgentFindResult.self)
        XCTAssertNil(missing.app)
        XCTAssertNotNil(missing.note)
    }

    func testReadLogsNeedsTheLogSwitch() throws {
        try Data("ready\n".utf8).write(to: directory.appendingPathComponent("web.log"))
        XCTAssertEqual(call(.readLogs, ["app": .string("web")], snapshot: snapshot(logs: false)).error?.code, .logAccessDisabled)
        let chunk = try XCTUnwrap(call(.readLogs, ["app": .string("web")]).result).decoded(as: AgentLogChunk.self)
        XCTAssertEqual(chunk.text, "ready\n")
        XCTAssertTrue(chunk.cursor.hasPrefix("r1800000000000:"))
    }

    func testOutOfRangeIntegersAreRejected() throws {
        for (method, key) in [(AgentMethod.readLogs, "tail"), (.exportLogs, "lines")] {
            let request = AgentRequest(id: 1, method: method, params: ["app": .string("web"), key: .number(Double(Int.max))])
            let response = AgentRequestHandler.handle(request, snapshot: snapshot())
            XCTAssertEqual(response.error?.code, .badRequest, key)
        }
    }

    func testDetectedURLIsReducedOnlyWhenItCameFromTheLogAndLogsAreOff() {
        let url = "http://user:pw@localhost:3000/lab?token=abc#frag"
        XCTAssertEqual(AgentURLDisclosure.url(url, fromLog: true, logAccessEnabled: false), "http://localhost:3000/lab")
        XCTAssertEqual(AgentURLDisclosure.url(url, fromLog: true, logAccessEnabled: true), url)
        XCTAssertEqual(AgentURLDisclosure.url(url, fromLog: false, logAccessEnabled: false), url)
        XCTAssertNil(AgentURLDisclosure.url("http://localhost:x?token=abc", fromLog: true, logAccessEnabled: false))
        XCTAssertNil(AgentURLDisclosure.url(nil, fromLog: true, logAccessEnabled: false))
    }

    func testEverythingNeedsAccessAndTerms() {
        XCTAssertEqual(call(.listApps, snapshot: snapshot(access: false)).error?.code, .accessDisabled)
        XCTAssertEqual(call(.hello, snapshot: snapshot(terms: false)).error?.code, .termsNotAccepted)
    }

    func testUnknownMethod() {
        let response = AgentRequestHandler.handle(
            AgentRequest(id: 1, method: .hello, params: [:]).with(method: "launch_rockets"), snapshot: snapshot(), ports: { [] })
        XCTAssertEqual(response.error?.code, .unknownMethod)
    }

    func testListPortsMarksOwners() throws {
        let ports = [
            PortInfo(port: 3000, pid: 5000, processGroupID: 4242, processName: "node", commandLine: "node next dev"),
            PortInfo(port: 5432, pid: 99, processGroupID: 99, processName: "postgres", commandLine: "postgres --password=hunter2"),
        ]
        let all = try XCTUnwrap(call(.listPorts, ports: ports).result).decoded(as: [AgentPort].self)
        XCTAssertEqual(all.first { $0.port == 3000 }?.appName, "web")
        XCTAssertNil(all.first { $0.port == 5432 }?.appName)
        // 登録アプリのものではないプロセスの引数は返さない。秘密が入りうる。
        XCTAssertEqual(all.first { $0.port == 3000 }?.command, "node next dev")
        XCTAssertNil(all.first { $0.port == 5432 }?.command)
        XCTAssertEqual(all.first { $0.port == 5432 }?.processName, "postgres")
        let registered = try XCTUnwrap(call(.listPorts, ["registered_only": .bool(true)], ports: ports).result)
            .decoded(as: [AgentPort].self)
        XCTAssertEqual(registered.map(\.port), [3000])
    }

    func testHello() throws {
        let hello = try XCTUnwrap(call(.hello).result).decoded(as: AgentHello.self)
        XCTAssertEqual(hello.protocolVersion, AgentConstants.protocolVersion)
        XCTAssertEqual(hello.appVersion, "1.1.0")
        XCTAssertTrue(hello.methods.contains("read_logs"))
    }
}

private extension AgentRequest {
    func with(method: String) -> AgentRequest {
        var copy = self
        copy.method = method
        return copy
    }
}

final class AgentControlServerTests: XCTestCase {

    private var directory: URL!
    private var socketURL: URL!

    override func setUpWithError() throws {
        // sun_path は 104 バイトまでなので、短い名前にする。
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ag-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        socketURL = directory.appendingPathComponent("c.sock")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeServer(accept: Bool) throws -> AgentControlServer {
        try AgentControlServer(socketURL: socketURL, verifyPeer: { _ in accept }) { request, _ in
            .success(id: request.id, .string("echo \(request.method)"))
        }
    }

    func testAnswersAVerifiedClient() throws {
        let server = try makeServer(accept: true)
        defer { server.stop() }
        let client = try AgentSocketClient(socketURL: socketURL, timeout: 5)
        let first = try client.send(AgentRequest(id: 1, method: .listApps))
        XCTAssertEqual(first, .success(id: 1, .string("echo list_apps")))
        let second = try client.send(AgentRequest(id: 2, method: .hello))
        XCTAssertEqual(second.result, .string("echo hello"))
    }

    func testRejectedClientGetsNothing() throws {
        let server = try makeServer(accept: false)
        defer { server.stop() }
        let client = try AgentSocketClient(socketURL: socketURL, timeout: 5)
        XCTAssertThrowsError(try client.send(AgentRequest(id: 1, method: .listApps))) { error in
            XCTAssertEqual(error as? AgentSocketClient.ClientError, .closed)
        }
    }

    func testSocketIsOwnerOnlyAndRemovedOnStop() throws {
        let server = try makeServer(accept: true)
        let attributes = try FileManager.default.attributesOfItem(atPath: socketURL.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.int16Value, 0o600)
        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: socketURL.path))
        XCTAssertThrowsError(try AgentSocketClient(socketURL: socketURL, timeout: 1))
    }

    func testReplacesAStaleSocketButNotAFile() throws {
        let first = try makeServer(accept: true)
        withExtendedLifetime(first) {}
        // stop を呼ばずに終わった前回の AppPlanter が残したソケット。
        let second = try makeServer(accept: true)
        defer { second.stop() }
        XCTAssertNoThrow(try AgentSocketClient(socketURL: socketURL, timeout: 5).send(AgentRequest(id: 1, method: .hello)))

        let other = directory.appendingPathComponent("file.sock")
        try Data("not a socket".utf8).write(to: other)
        XCTAssertThrowsError(try AgentControlServer(socketURL: other) { request, _ in .success(id: request.id, .null) }) { error in
            XCTAssertEqual(error as? AgentControlServer.ServerError, .pathOccupied)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
    }

    func testDisconnectIsReportedWithTheSameConnectionID() throws {
        let seen = Box()
        let closed = expectation(description: "disconnected")
        let server = try AgentControlServer(socketURL: socketURL, verifyPeer: { _ in true },
                                            onDisconnect: { id in seen.set(closedID: id); closed.fulfill() }) { request, id in
            seen.set(requestID: id)
            return .success(id: request.id, .null)
        }
        defer { server.stop() }
        do {
            let client = try AgentSocketClient(socketURL: socketURL, timeout: 5)
            _ = try client.send(AgentRequest(id: 1, method: .hello))
        }
        wait(for: [closed], timeout: 5)
        XCTAssertNotNil(seen.requestID)
        XCTAssertEqual(seen.requestID, seen.closedID)
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var requestID: UUID?
        private(set) var closedID: UUID?
        func set(requestID: UUID) { lock.withLock { self.requestID = requestID } }
        func set(closedID: UUID) { lock.withLock { self.closedID = closedID } }
    }

    func testInvalidLineGetsBadRequest() throws {
        let server = try makeServer(accept: true)
        defer { server.stop() }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketURL.path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in raw.copyBytes(from: bytes); raw[bytes.count] = 0 }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        XCTAssertEqual(connected, 0)
        var wait = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        _ = "not json\n".withCString { write(descriptor, $0, strlen($0)) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = read(descriptor, &buffer, buffer.count)
        XCTAssertGreaterThan(count, 0)
        let response = try AgentLineCodec.decode(AgentResponse.self, from: Data(buffer[0..<count]).dropLast())
        XCTAssertEqual(response.error?.code, .badRequest)
    }
}

final class AgentPeerVerifierTests: XCTestCase {

    func testSameUserButNotTheAgentTool() throws {
        var pair: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        defer { close(pair[0]); close(pair[1]) }

        XCTAssertTrue(AgentPeerVerifier.isSameUser(pair[0]))
        XCTAssertNotNil(AgentPeerVerifier.auditToken(pair[0]))
        // 相手はテストの宿（AppPlanter 本体）なので、ツールの識別子の要件は満たさない。
        XCTAssertFalse(AgentPeerVerifier.verify(pair[0]))
        XCTAssertFalse(AgentPeerVerifier.verify(pair[0], requirement: AgentConstants.developmentRequirement(identifier: AgentConstants.toolIdentifier)))
        // 読めない要件は、満たさないものとして扱う。
        XCTAssertFalse(AgentPeerVerifier.verify(pair[0], requirement: "this is not a requirement"))
    }
}
