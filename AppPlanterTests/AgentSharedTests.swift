import XCTest
@testable import AppPlanter

final class JSONValueTests: XCTestCase {

    func testRoundTripKeepsIntegersWithoutFraction() throws {
        let value = JSONValue.object(["id": .number(42), "ratio": .number(0.5), "ok": .bool(true), "none": .null])
        let data = try JSONEncoder().encode(value)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"id\":42"), text)
        XCTAssertFalse(text.contains("42.0"), text)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: data), value)
    }

    func testBoolIsNotReadAsNumber() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data("[true, 1]".utf8))
        XCTAssertEqual(value, .array([.bool(true), .number(1)]))
    }

    func testIntValueRejectsFractions() {
        XCTAssertEqual(JSONValue.number(3).intValue, 3)
        XCTAssertNil(JSONValue.number(3.5).intValue)
        XCTAssertNil(JSONValue.string("3").intValue)
    }

    func testIntValueRejectsNumbersOutsideInt() {
        // Int.max は Double にすると 2^63 になり、Int に入らない。
        XCTAssertNil(JSONValue.number(Double(Int.max)).intValue)
        XCTAssertNil(JSONValue.number(1e300).intValue)
        XCTAssertNil(JSONValue.number(.infinity).intValue)
        XCTAssertNil(JSONValue.number(.nan).intValue)
        XCTAssertEqual(JSONValue.number(Double(Int.min)).intValue, Int.min)
    }

    func testEncodingCodableValue() throws {
        let status = AgentAppStatus(kind: .crashed, exitCode: 1)
        let value = try JSONValue.encoding(status)
        XCTAssertEqual(value["kind"], .string("crashed"))
        XCTAssertEqual(try value.decoded(as: AgentAppStatus.self), status)
    }
}

final class AgentLineBufferTests: XCTestCase {

    func testSplitsLinesAcrossChunks() throws {
        var buffer = AgentLineBuffer()
        XCTAssertEqual(try buffer.append(Data("{\"a\":".utf8)), [])
        let lines = try buffer.append(Data("1}\n\n{\"b\":2}\r\n{\"c\"".utf8))
        XCTAssertEqual(lines.map { String(decoding: $0, as: UTF8.self) }, ["{\"a\":1}", "{\"b\":2}"])
        XCTAssertEqual(try buffer.append(Data(":3}\n".utf8)).map { String(decoding: $0, as: UTF8.self) }, ["{\"c\":3}"])
    }

    func testRejectsAnEndlessLine() {
        var buffer = AgentLineBuffer()
        let big = Data(repeating: 0x61, count: AgentLineBuffer.maxLineBytes + 1)
        XCTAssertThrowsError(try buffer.append(big))
    }

    func testEncodedLineHasNoInnerNewline() throws {
        let response = AgentResponse.success(id: 1, .string("line 1\nline 2"))
        let data = try AgentLineCodec.encode(response)
        XCTAssertEqual(data.filter { $0 == 0x0A }.count, 1)
        XCTAssertEqual(data.last, 0x0A)
        XCTAssertEqual(try AgentLineCodec.decode(AgentResponse.self, from: data.dropLast()), response)
    }
}

final class MCPSessionTests: XCTestCase {

    private func message(_ id: Int?, _ method: String, _ params: [String: JSONValue] = [:]) -> JSONValue {
        var object: [String: JSONValue] = ["jsonrpc": .string("2.0"), "method": .string(method), "params": .object(params)]
        if let id { object["id"] = .number(Double(id)) }
        return .object(object)
    }

    private let unused: MCPSession.Call = { request in
        XCTFail("unexpected call \(request.method)")
        return .failure(id: request.id, AgentError(.internal, "unused"))
    }

    func testInitializeEchoesSupportedVersionAndReturnsInstructions() {
        var session = MCPSession(serverVersion: "1.1.0")
        let reply = session.handle(message(1, "initialize", [
            "protocolVersion": .string("2025-06-18"),
            "clientInfo": .object(["name": .string("claude-code"), "version": .string("2.0")]),
        ]), call: unused)
        XCTAssertEqual(reply?["id"], .number(1))
        XCTAssertEqual(reply?["result"]?["protocolVersion"], .string("2025-06-18"))
        XCTAssertEqual(reply?["result"]?["instructions"], .string(MCPToolCatalog.instructions))
        XCTAssertEqual(session.client, AgentClientInfo(name: "claude-code", version: "2.0", mode: "mcp"))
    }

    func testInitializeFallsBackToLatestVersion() {
        var session = MCPSession(serverVersion: "1.1.0")
        let reply = session.handle(message(1, "initialize", ["protocolVersion": .string("1999-01-01")]), call: unused)
        XCTAssertEqual(reply?["result"]?["protocolVersion"], .string(MCPToolCatalog.supportedProtocolVersions[0]))
    }

    func testNotificationsGetNoReply() {
        var session = MCPSession(serverVersion: "1")
        XCTAssertNil(session.handle(message(nil, "notifications/initialized"), call: unused))
    }

    func testToolsListHasEveryTool() {
        var session = MCPSession(serverVersion: "1")
        let reply = session.handle(message(2, "tools/list"), call: unused)
        guard case .array(let tools)? = reply?["result"]?["tools"] else { return XCTFail("no tools") }
        let names = tools.compactMap { $0["name"]?.stringValue }
        XCTAssertEqual(Set(names), Set(AgentMethod.allCases.filter { $0 != .hello }.map(\.rawValue)))
        XCTAssertTrue(tools.allSatisfy { $0["inputSchema"]?["type"] == .string("object") })
    }

    func testToolCallBecomesAgentRequest() {
        var session = MCPSession(serverVersion: "1")
        _ = session.handle(message(1, "initialize", ["clientInfo": .object(["name": .string("codex")])]), call: unused)
        var received: AgentRequest?
        let reply = session.handle(message(3, "tools/call", [
            "name": .string("read_logs"),
            "arguments": .object(["app": .string("web"), "tail": .number(50)]),
        ])) { request in
            received = request
            return .success(id: request.id, .object(["text": .string("ready\n")]))
        }
        XCTAssertEqual(received?.method, "read_logs")
        XCTAssertEqual(received?.params["tail"], .number(50))
        XCTAssertEqual(received?.client?.name, "codex")
        XCTAssertEqual(reply?["result"]?["isError"], .bool(false))
    }

    func testToolCallRejectsWrongArguments() {
        var session = MCPSession(serverVersion: "1")
        for arguments: [String: JSONValue] in [
            [:],                                              // app が無い
            ["app": .number(1)],                              // 型が違う
            ["app": .string("web"), "tail": .number(1.5)],    // 整数でない
            ["app": .string("web"), "rm": .string("-rf")],    // 知らない引数
        ] {
            let reply = session.handle(message(4, "tools/call", [
                "name": .string("read_logs"), "arguments": .object(arguments),
            ]), call: unused)
            XCTAssertEqual(reply?["result"]?["isError"], .bool(true), "\(arguments)")
        }
    }

    func testOperateToolArguments() {
        var session = MCPSession(serverVersion: "1")
        var received: AgentRequest?
        let reply = session.handle(message(7, "tools/call", [
            "name": .string("set_domain_enabled"),
            "arguments": .object(["app": .string("web"), "enabled": .bool(true)]),
        ])) { request in
            received = request
            return .success(id: request.id, .object([:]))
        }
        XCTAssertEqual(reply?["result"]?["isError"], .bool(false))
        XCTAssertEqual(received?.method, "set_domain_enabled")
        XCTAssertEqual(received?.params["enabled"], .bool(true))

        for arguments: [String: JSONValue] in [
            ["app": .string("web"), "enabled": .string("yes")],
            ["app": .string("web")],
        ] {
            let bad = session.handle(message(8, "tools/call", [
                "name": .string("set_domain_enabled"), "arguments": .object(arguments),
            ]), call: unused)
            XCTAssertEqual(bad?["result"]?["isError"], .bool(true), "\(arguments)")
        }
        let badTimeout = session.handle(message(9, "tools/call", [
            "name": .string("start_app"), "arguments": .object(["app": .string("web"), "timeout": .number(2.5)]),
        ]), call: unused)
        XCTAssertEqual(badTimeout?["result"]?["isError"], .bool(true))
    }

    func testInstructionsMentionPermission() {
        XCTAssertTrue(MCPToolCatalog.instructions.contains("approvalRequired"))
        XCTAssertTrue(MCPToolCatalog.instructions.contains("never kill"))
    }

    func testAgentErrorBecomesToolError() {
        var session = MCPSession(serverVersion: "1")
        let reply = session.handle(message(5, "tools/call", ["name": .string("list_apps")])) {
            .failure(id: $0.id, AgentError(.accessDisabled, "off"))
        }
        XCTAssertEqual(reply?["result"]?["isError"], .bool(true))
        guard case .array(let content)? = reply?["result"]?["content"] else { return XCTFail() }
        XCTAssertEqual(content.first?["text"], .string("accessDisabled: off"))
    }

    func testUnknownMethodAndBadMessage() {
        var session = MCPSession(serverVersion: "1")
        XCTAssertEqual(session.handle(message(6, "resources/list"), call: unused)?["error"]?["code"], .number(-32601))
        XCTAssertEqual(session.handle(.string("x"), call: unused)?["error"]?["code"], .number(-32600))
    }
}

final class AgentPermissionPolicyTests: XCTestCase {

    func testReadMethodsNeedTermsAccessAndLogSwitch() {
        for method in AgentMethod.allCases where method.tier == .read {
            for access in [false, true] {
                for logs in [false, true] {
                    for terms in [false, true] {
                        let error = AgentPermissionPolicy.check(
                            method: method, accessEnabled: access, logAccessEnabled: logs, termsAccepted: terms)
                        let expected: AgentError.Code?
                        if !terms { expected = .termsNotAccepted }
                        else if !access { expected = .accessDisabled }
                        else if method.readsLogs && !logs { expected = .logAccessDisabled }
                        else if method.needsRequestsSwitch { expected = .requestsDisabled }
                        else { expected = nil }
                        XCTAssertEqual(error?.code, expected, "\(method) access=\(access) logs=\(logs) terms=\(terms)")
                    }
                }
            }
        }
    }

    func testReadMethodsIgnoreOperateSettings() {
        XCTAssertNil(AgentPermissionPolicy.check(method: .getApp, accessEnabled: true, logAccessEnabled: false,
                                                 termsAccepted: true, operateEnabled: false, appExcluded: true,
                                                 clientApproval: .denied))
    }

    func testOperateOrder() {
        func code(operate: Bool, excluded: Bool, approval: AgentPermissionPolicy.ClientApproval,
                  access: Bool = true, terms: Bool = true) -> AgentError.Code? {
            AgentPermissionPolicy.check(method: .startApp, accessEnabled: access, logAccessEnabled: false,
                                        termsAccepted: terms, operateEnabled: operate, appExcluded: excluded,
                                        clientApproval: approval)?.code
        }
        XCTAssertEqual(code(operate: true, excluded: false, approval: .approved, terms: false), .termsNotAccepted)
        XCTAssertEqual(code(operate: true, excluded: false, approval: .approved, access: false), .accessDisabled)
        // スイッチが OFF なら、除外やクライアントの許可より先に断る（確認の画面を出さない）。
        XCTAssertEqual(code(operate: false, excluded: true, approval: .unknown), .operateDisabled)
        XCTAssertEqual(code(operate: true, excluded: true, approval: .unknown), .appExcluded)
        XCTAssertEqual(code(operate: true, excluded: false, approval: .unknown), .approvalRequired)
        XCTAssertEqual(code(operate: true, excluded: false, approval: .denied), .clientDenied)
        XCTAssertNil(code(operate: true, excluded: false, approval: .approved))
    }

    func testEveryOperateMethodIsGated() {
        for method in AgentMethod.allCases where method.tier == .operate {
            XCTAssertEqual(AgentPermissionPolicy.check(method: method, accessEnabled: true, logAccessEnabled: true,
                                                       termsAccepted: true)?.code, .operateDisabled, "\(method)")
        }
    }
}

final class AgentPortConflictTests: XCTestCase {

    private func port(_ number: Int, pid: Int, group: Int? = nil, name: String = "node") -> PortInfo {
        PortInfo(port: number, pid: pid, processGroupID: group ?? pid, processName: name, commandLine: "node server.js")
    }

    func testExpectedPortPrefersLoopbackConfiguredURL() {
        XCTAssertEqual(AgentPortConflict.expectedPort(configuredURL: "http://localhost:4000", lastDetectedPort: 3000), 4000)
        XCTAssertEqual(AgentPortConflict.expectedPort(configuredURL: "https://web.test", lastDetectedPort: 3000), 3000)
        XCTAssertEqual(AgentPortConflict.expectedPort(configuredURL: nil, lastDetectedPort: nil), nil)
    }

    func testOtherProcessBlocks() {
        let ports = [port(3000, pid: 900, name: "ruby")]
        XCTAssertEqual(AgentPortConflict.blocker(port: 3000, ports: ports, ownProcessGroups: [])?.pid, 900)
        XCTAssertNil(AgentPortConflict.blocker(port: 3001, ports: ports, ownProcessGroups: []))
        XCTAssertNil(AgentPortConflict.blocker(port: nil, ports: ports, ownProcessGroups: []))
    }

    func testOwnProcessGroupDoesNotBlock() {
        let ports = [port(3000, pid: 5001, group: 5000)]
        XCTAssertNil(AgentPortConflict.blocker(port: 3000, ports: ports, ownProcessGroups: [5000]))
    }

    func testDescriptionNamesTheProcess() {
        let text = AgentPortConflict.describe(port(3000, pid: 42, name: "ruby"))
        XCTAssertTrue(text.contains("3000") && text.contains("ruby") && text.contains("42"), text)
    }

    /// AppPlanter が起動していないプロセスの引数は伝えない。
    func testDescriptionLeavesOutTheCommandLine() {
        let blocker = PortInfo(port: 3000, pid: 42, processGroupID: 42, processName: "ruby", commandLine: "ruby app.rb --token=s3cret")
        XCTAssertFalse(AgentPortConflict.describe(blocker).contains("s3cret"))
    }
}

final class AgentReadinessTests: XCTestCase {

    func testChecks() {
        XCTAssertEqual(AgentReadiness.check(detectedURL: "http://localhost:3000", configuredURL: nil, elapsed: 0), .probe(port: 3000))
        XCTAssertEqual(AgentReadiness.check(detectedURL: nil, configuredURL: "https://staging.example.com", elapsed: 1), .notYet)
        XCTAssertEqual(AgentReadiness.check(detectedURL: nil, configuredURL: "https://staging.example.com", elapsed: 3), .ready)
        XCTAssertEqual(AgentReadiness.check(detectedURL: "https://web.test", configuredURL: nil, elapsed: 0), .ready)
        XCTAssertEqual(AgentReadiness.check(detectedURL: nil, configuredURL: nil, elapsed: 60), .notYet)
    }

    func testTimeoutIsClamped() {
        XCTAssertEqual(AgentReadiness.timeout(nil), 45)
        XCTAssertEqual(AgentReadiness.timeout(0), 1)
        XCTAssertEqual(AgentReadiness.timeout(600), 120)
    }
}

final class AgentAppMatcherTests: XCTestCase {

    private func app(_ name: String, _ dir: String) -> DevApp {
        DevApp(name: name, workingDirectory: dir, shellCommand: "npm run dev")
    }

    private let identity: (String) -> String = { $0 }

    func testDeepestFolderWins() {
        let outer = app("monorepo", "/work/repo")
        let inner = app("web", "/work/repo/apps/web")
        let apps = [outer, inner]
        XCTAssertEqual(AgentAppMatcher.app(containing: "/work/repo/apps/web/src", in: apps, resolve: identity), .found(inner))
        XCTAssertEqual(AgentAppMatcher.app(containing: "/work/repo/apps/api", in: apps, resolve: identity), .found(outer))
        XCTAssertEqual(AgentAppMatcher.app(containing: "/work/repo", in: apps, resolve: identity), .found(outer))
    }

    func testComparesWholePathComponents() {
        let apps = [app("b", "/a/b")]
        XCTAssertEqual(AgentAppMatcher.app(containing: "/a/bc", in: apps, resolve: identity), .none)
        XCTAssertEqual(AgentAppMatcher.app(containing: "/a/b/", in: apps, resolve: identity), .found(apps[0]))
        XCTAssertEqual(AgentAppMatcher.app(containing: "/a", in: apps, resolve: identity), .none)
    }

    func testSameFolderIsAmbiguous() {
        let apps = [app("web", "/w"), app("worker", "/w")]
        XCTAssertEqual(AgentAppMatcher.app(containing: "/w/x", in: apps, resolve: identity), .ambiguous(apps))
    }

    func testRelativePathMatchesNothing() {
        XCTAssertEqual(AgentAppMatcher.app(containing: "src", in: [app("a", "/a")], resolve: identity), .none)
    }

    func testSymlinksAreResolved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AgentMatcher-\(UUID().uuidString)")
        let real = root.appendingPathComponent("real/project")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("real"))

        let project = app("project", real.path)
        XCTAssertEqual(AgentAppMatcher.app(containing: link.appendingPathComponent("project/src").path, in: [project]), .found(project))
    }

    func testByNameOrID() {
        let web = app("Web", "/w")
        let apps = [web, app("api", "/a"), app("API", "/b")]
        XCTAssertEqual(AgentAppMatcher.app(named: "web", in: apps), .found(web))
        XCTAssertEqual(AgentAppMatcher.app(named: web.id.uuidString, in: apps), .found(web))
        XCTAssertEqual(AgentAppMatcher.app(named: "Api", in: apps), .ambiguous([apps[1], apps[2]]))
        XCTAssertEqual(AgentAppMatcher.app(named: "nope", in: apps), .none)
    }
}

final class ProcessRunOutcomeTests: XCTestCase {

    func testStatus() {
        XCTAssertEqual(ProcessRunOutcome.status(isRunning: true, last: .crashed(exitCode: 1)).kind, .running)
        XCTAssertEqual(ProcessRunOutcome.status(isRunning: false, last: nil).kind, .stopped)
        XCTAssertEqual(ProcessRunOutcome.status(isRunning: false, last: .stopped).kind, .stopped)
        XCTAssertEqual(ProcessRunOutcome.status(isRunning: false, last: .crashed(exitCode: 3)),
                       AgentAppStatus(kind: .crashed, exitCode: 3))
        XCTAssertEqual(ProcessRunOutcome.status(isRunning: false, last: .failedToStart(message: "no dir")),
                       AgentAppStatus(kind: .failedToStart, message: "no dir"))
    }

    func testFromExitClassifier() {
        XCTAssertEqual(ProcessRunOutcome(.stopped), .stopped)
        XCTAssertEqual(ProcessRunOutcome(.crashed(exitCode: 2)), .crashed(exitCode: 2))
    }
}
