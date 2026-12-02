import XCTest
@testable import AppPlanter

final class AgentRequestPolicyTests: XCTestCase {

    private func code(_ method: AgentMethod, requests: Bool = true, excluded: Bool = false, ignored: Bool = false,
                      operate: Bool = false) -> AgentError.Code? {
        AgentPermissionPolicy.check(method: method, accessEnabled: true, logAccessEnabled: false, termsAccepted: true,
                                    operateEnabled: operate, appExcluded: excluded, clientApproval: .unknown,
                                    requestsEnabled: requests, clientIgnored: ignored)?.code
    }

    func testRequestOrder() {
        XCTAssertEqual(code(.requestDomain, requests: false, excluded: true, ignored: true), .requestsDisabled)
        XCTAssertEqual(code(.requestDomain, excluded: true, ignored: true), .appExcluded)
        XCTAssertEqual(code(.requestRegisterApp, ignored: true), .clientDenied)
        XCTAssertNil(code(.requestRegisterApp))
    }

    func testRequestsDoNotNeedOperateOrClientApproval() {
        // 依頼は毎回利用者が確かめるので、起動・停止のスイッチや初回の許可は要らない。
        for method in AgentMethod.allCases where method.tier == .request {
            XCTAssertNil(code(method, operate: false), "\(method)")
        }
    }

    func testGetRequestNeedsTheRequestsSwitch() {
        XCTAssertEqual(code(.getRequest, requests: false), .requestsDisabled)
        XCTAssertNil(code(.getRequest))
    }
}

final class AgentRequestBookTests: XCTestCase {

    func testOneAtATime() throws {
        var book = AgentRequestBook()
        let first = try book.open(kind: .registerApp, id: "a")
        XCTAssertEqual(first.status, .pending)
        XCTAssertThrowsError(try book.open(kind: .domain)) { XCTAssertEqual(($0 as? AgentError)?.code, .busy) }
        book.finish("a", approved: true, appID: "app-1")
        XCTAssertEqual(book.status(of: "a")?.status, .approved)
        XCTAssertEqual(book.status(of: "a")?.appID, "app-1")
        XCTAssertNoThrow(try book.open(kind: .domain, id: "b"))
    }

    func testFinishIsRecordedOnce() throws {
        var book = AgentRequestBook()
        _ = try book.open(kind: .stopProcess, id: "a")
        book.finish("a", approved: false)
        book.finish("a", approved: true)
        XCTAssertEqual(book.status(of: "a")?.status, .declined)
        book.finish("unknown", approved: true)
        XCTAssertNil(book.status(of: "unknown"))
    }

    func testKeepsTheLatestRequests() throws {
        var book = AgentRequestBook()
        for index in 0..<(AgentRequestBook.limit + 5) {
            _ = try book.open(kind: .domain, id: "\(index)")
            book.finish("\(index)", approved: false)
        }
        XCTAssertEqual(book.requests.count, AgentRequestBook.limit)
        XCTAssertNil(book.status(of: "0"))
        XCTAssertNotNil(book.status(of: "\(AgentRequestBook.limit + 4)"))
    }

    func testIgnoredClients() {
        var book = AgentRequestBook()
        book.ignore("noisy-agent")
        XCTAssertTrue(book.ignoredClients.contains("noisy-agent"))
    }
}

@MainActor
final class AgentRegistrationDraftTests: XCTestCase {

    func testBuildsADraftLikeTheURLScheme() throws {
        let draft = try AgentRegistrationDraft.make(dir: "/work/shop", name: nil, command: "pnpm dev", url: "http://localhost:4000",
                                                    group: "Clients", requester: "claude-code", suggestCommand: { _ in nil })
        XCTAssertEqual(draft.name, "shop")
        XCTAssertEqual(draft.workingDirectory, "/work/shop")
        XCTAssertEqual(draft.shellCommand, "pnpm dev")
        XCTAssertEqual(draft.localURL, "http://localhost:4000")
        XCTAssertEqual(draft.groupName, "Clients")
        XCTAssertEqual(draft.requester, "claude-code")
    }

    func testSuggestsACommandWhenMissing() throws {
        let draft = try AgentRegistrationDraft.make(dir: "/work/shop", name: "Shop", command: nil, url: nil, group: nil,
                                                    requester: "codex", suggestCommand: { _ in "npm run dev" })
        XCTAssertEqual(draft.shellCommand, "npm run dev")
        XCTAssertEqual(draft.name, "Shop")
    }

    func testRejectsWhatTheURLSchemeRejects() {
        XCTAssertThrowsError(try AgentRegistrationDraft.make(dir: "relative/path", name: nil, command: "x", url: nil, group: nil,
                                                             requester: "a", suggestCommand: { _ in nil }))
        XCTAssertThrowsError(try AgentRegistrationDraft.make(dir: "/work/x", name: nil, command: "x", url: "file:///etc/passwd",
                                                             group: nil, requester: "a", suggestCommand: { _ in nil }))
    }

    func testCommandWithSpecialCharactersSurvives() throws {
        let command = "npm run dev -- --port 3000 && echo 'ok' # 日本語"
        let draft = try AgentRegistrationDraft.make(dir: "/work/プロジェクト", name: nil, command: command, url: nil, group: nil,
                                                    requester: "a", suggestCommand: { _ in nil })
        XCTAssertEqual(draft.shellCommand, command)
        XCTAssertEqual(draft.workingDirectory, "/work/プロジェクト")
    }
}

final class AgentDomainRequestTests: XCTestCase {

    private let app = DevApp(name: "web", workingDirectory: "/w", shellCommand: "npm run dev")

    func testOnlyDevelopmentNames() throws {
        XCTAssertEqual(try AgentDomainRequest.validate(hostname: "Web.Test", app: app, configuration: .empty), "web.test")
        XCTAssertThrowsError(try AgentDomainRequest.validate(hostname: "example.com", app: app, configuration: .empty))
        XCTAssertThrowsError(try AgentDomainRequest.validate(hostname: "github.com", app: app, configuration: .empty))
        XCTAssertThrowsError(try AgentDomainRequest.validate(hostname: "bad name.test", app: app, configuration: .empty))
        XCTAssertThrowsError(try AgentDomainRequest.validate(hostname: "", app: app, configuration: .empty))
    }

    func testRejectsNamesAlreadyInUse() {
        var configuration = HostsConfiguration.empty
        configuration = HostsConfigurationEditing.settingHostnames(["web.test"], forApp: app.id, in: configuration)
        XCTAssertThrowsError(try AgentDomainRequest.validate(hostname: "web.test", app: app, configuration: configuration))
        let other = DevApp(name: "api", workingDirectory: "/a", shellCommand: "x")
        XCTAssertThrowsError(try AgentDomainRequest.validate(hostname: "web.test", app: other, configuration: configuration))
        XCTAssertNoThrow(try AgentDomainRequest.validate(hostname: "api.test", app: other, configuration: configuration))
    }
}

final class AgentStopRequestTests: XCTestCase {

    func testTarget() throws {
        let ports = [
            PortInfo(port: 3000, pid: 700, processGroupID: 700, processName: "ruby", commandLine: "rails s"),
            PortInfo(port: 4000, pid: 801, processGroupID: 800, processName: "node", commandLine: "next dev"),
        ]
        let owners = [PortOwnerMatcher.RunningApp(id: UUID(), name: "web", pid: 800, detectedPort: nil)]
        XCTAssertEqual(try AgentStopRequest.target(port: 3000, ports: ports, registeredOwners: owners).pid, 700)
        XCTAssertThrowsError(try AgentStopRequest.target(port: 4000, ports: ports, registeredOwners: owners)) {
            XCTAssertTrue(($0 as? AgentError)?.message.contains("stop_app") == true)
        }
        XCTAssertThrowsError(try AgentStopRequest.target(port: 5000, ports: ports, registeredOwners: owners))
    }
}

final class AgentRequestToolTests: XCTestCase {

    func testRequestToolsAreListedWithRequiredArguments() {
        XCTAssertEqual(MCPToolCatalog.tool(named: "request_register_app")?.required, ["dir"])
        XCTAssertEqual(MCPToolCatalog.tool(named: "request_domain")?.required, ["app", "hostname"])
        XCTAssertEqual(MCPToolCatalog.tool(named: "request_stop_process")?.required, ["port"])
        XCTAssertEqual(MCPToolCatalog.tool(named: "get_request")?.required, ["id"])
        XCTAssertTrue(MCPToolCatalog.instructions.contains("get_request"))
    }

    func testStopPortMustBeAnInteger() throws {
        let tool = try XCTUnwrap(MCPToolCatalog.tool(named: "request_stop_process"))
        XCTAssertThrowsError(try MCPToolCatalog.params(for: tool, arguments: ["port": .string("3000")]))
        XCTAssertNoThrow(try MCPToolCatalog.params(for: tool, arguments: ["port": .number(3000)]))
    }
}
