import XCTest
import Combine
@testable import AppPlanter

/// 待ち受けず、受けた指示だけを覚える。
nonisolated private final class FakeServer: HTTPSServing, @unchecked Sendable {
    let onState: @Sendable (HTTPSProxyServer.State) -> Void
    private(set) var starts: [(port: UInt16, routes: [String: HTTPSRoute])] = []
    private(set) var updates: [[String: HTTPSRoute]] = []
    private(set) var stopCount = 0
    var nextState = HTTPSProxyServer.State.running

    init(_ onState: @escaping @Sendable (HTTPSProxyServer.State) -> Void) { self.onState = onState }
    func start(port: UInt16, identity: SecIdentity, routes: [String: HTTPSRoute]) {
        starts.append((port, routes))
        onState(nextState)
    }
    func update(routes: [String: HTTPSRoute]) { updates.append(routes) }
    func stop() {
        stopCount += 1
        onState(.stopped)
    }
}

@MainActor
final class HTTPSStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var directory: URL!
    private var trust: MemoryTrustStore!
    private var server: FakeServer!
    private let appID = UUID()

    override func setUp() async throws {
        (suiteName, defaults) = TestDefaults.make("HTTPSStoreTests")
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AppPlanterHTTPS-\(UUID().uuidString)")
        trust = MemoryTrustStore()
    }

    override func tearDown() async throws {
        TestDefaults.tearDown(suiteName: suiteName, defaults: defaults)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeStore() -> HTTPSStore {
        let authority = LocalCertificateAuthority(directory: directory, keyStore: MemoryKeyStore(), trustStore: trust)
        return HTTPSStore(defaults: defaults, authority: authority) { onState in
            let server = FakeServer(onState)
            self.server = server
            return server
        }
    }

    private func input(url: String? = "http://localhost:3000", hostname: String = "a.test", enabled: Bool = true,
                       https: Bool = true, terms: Bool = true) -> HTTPSStore.Input {
        HTTPSStore.Input(
            configuration: HostsConfiguration(appDomains: [
                AppDomainBinding(appID: appID, hostnames: [hostname], isEnabled: enabled, usesHTTPS: https),
            ]),
            urlByAppID: url.map { [appID: $0] } ?? [:],
            hasAcceptedTerms: terms
        )
    }

    private func waitUntil(_ condition: @MainActor () -> Bool, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out", line: line)
    }

    func testDoesNotListenUntilTrusted() async {
        let store = makeStore()
        store.sync(input())
        await waitUntil { store.problem == .needsTrust }
        XCTAssertTrue(server.starts.isEmpty)
        XCTAssertEqual(trust.promptCount, 0)
        XCTAssertNil(store.activePort(for: appID))
    }

    func testPrepareStartsServing() async {
        let store = makeStore()
        store.sync(input())
        let failure = await store.prepare()
        XCTAssertNil(failure)
        await waitUntil { store.serverState == .running }
        XCTAssertEqual(server.starts.last?.port, 443)
        XCTAssertEqual(server.starts.last?.routes, ["a.test": .upstream(hosts: ["::1", "127.0.0.1"], port: 3000)])
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.activePort(for: appID), 443)
        XCTAssertFalse(store.needsTrust(for: ["b.test"]))
        XCTAssertTrue(store.needsTrust(for: ["b.plant"]))
    }

    func testCancelledPromptKeepsHTTPSOff() async {
        trust.cancels = true
        let store = makeStore()
        store.sync(input())
        let failure = await store.prepare()
        XCTAssertEqual(failure, .cancelled)
        XCTAssertTrue(server.starts.isEmpty)
    }

    func testURLChangeOnlyUpdatesRoutes() async {
        let store = makeStore()
        store.sync(input())
        _ = await store.prepare()
        await waitUntil { store.serverState == .running }
        let starts = server.starts.count
        store.sync(input(url: "http://localhost:4000"))
        XCTAssertEqual(server.starts.count, starts)
        XCTAssertEqual(server.updates.last, ["a.test": .upstream(hosts: ["::1", "127.0.0.1"], port: 4000)])
    }

    /// URL の検出で先に描き直された画面が http のまま残らないよう、行き先の変化を知らせる。
    func testRouteChangeNotifiesViews() async {
        let store = makeStore()
        store.sync(input(url: nil))
        _ = await store.prepare()
        await waitUntil { store.serverState == .running }
        var notified = 0
        let cancellable = store.objectWillChange.sink { notified += 1 }
        store.sync(input())
        XCTAssertEqual(notified, 1)
        store.sync(input())
        XCTAssertEqual(notified, 1)
        cancellable.cancel()
    }

    func testLinkUsesHTTPSUnlessAppCannotBeForwarded() async {
        let store = makeStore()
        store.sync(input())
        _ = await store.prepare()
        await waitUntil { store.serverState == .running }
        for (url, expected) in [("http://localhost:3000", 443), (nil, 443),
                                ("https://localhost:3000", nil), ("https://other.example", nil)] as [(String?, UInt16?)] {
            store.sync(input(url: url))
            XCTAssertEqual(store.activePort(for: appID), expected, url ?? "nil")
        }
    }

    func testResolvedURLWithHTTPS() {
        let processes = ProcessManager(preparesRuntime: false)
        var app = DevApp(id: appID, name: "a", workingDirectory: "/", shellCommand: "x")
        XCTAssertNil(processes.resolvedURL(for: app, preferredHost: "a.test"))
        XCTAssertEqual(processes.resolvedURL(for: app, preferredHost: "a.test", httpsPort: 443), "https://a.test")
        XCTAssertEqual(processes.resolvedURL(for: app, preferredHost: "a.test", httpsPort: 8443), "https://a.test:8443")
        app.localURL = "http://localhost:3000/admin"
        XCTAssertEqual(processes.resolvedURL(for: app, preferredHost: "a.test", httpsPort: 443), "https://a.test/admin")
        XCTAssertEqual(processes.resolvedURL(for: app, preferredHost: "a.test"), "http://a.test:3000/admin")
    }

    /// 規約未同意、ドメイン OFF、HTTPS OFF では待ち受けない。
    func testStopsWhenNotApplicable() async {
        let store = makeStore()
        store.sync(input())
        _ = await store.prepare()
        for stopped in [input(terms: false), input(enabled: false), input(https: false)] {
            store.sync(input(), force: true)
            await waitUntil { store.serverState == .running }
            let stops = server.stopCount
            store.sync(stopped)
            XCTAssertEqual(store.serverState, .stopped)
            XCTAssertGreaterThan(server.stopCount, stops)
        }
    }

    func testPortInUseIsReportedAndRetried() async {
        let store = makeStore()
        store.sync(input())
        server.nextState = .portInUse
        _ = await store.prepare()
        await waitUntil { store.problem == .portInUse(443) }
        XCTAssertNil(store.activePort(for: appID))
        server.nextState = .running
        await store.reload()
        await waitUntil { store.serverState == .running }
        XCTAssertNil(store.problem)
    }

    func testPortIsSavedAndRestarts() async {
        let store = makeStore()
        store.sync(input())
        _ = await store.prepare()
        store.setPort(8443)
        await waitUntil { self.server.starts.last?.port == 8443 && store.activePort(for: self.appID) == 8443 }
        XCTAssertEqual(makeStore().port, 8443)
        defaults.set(70_000, forKey: HTTPSStore.portKey)
        XCTAssertEqual(makeStore().port, 443)
    }

    func testNewDomainOutsideScopeNeedsTrustAgain() async {
        let store = makeStore()
        store.sync(input())
        _ = await store.prepare()
        store.sync(input(hostname: "a.plant"))
        await waitUntil { store.problem == .needsTrust }
        _ = await store.prepare()
        await waitUntil { store.serverState == .running }
        XCTAssertEqual(trust.promptCount, 2)
    }

    func testRemoveAuthorityStopsServing() async {
        let store = makeStore()
        store.sync(input())
        _ = await store.prepare()
        await waitUntil { store.serverState == .running }
        let failure = await store.removeAuthority()
        XCTAssertNil(failure)
        await waitUntil { store.problem == .needsTrust }
        XCTAssertTrue(trust.trusted.isEmpty)
        XCTAssertEqual(store.authorityStatus, .missing)
    }

    func testBackupRoundTripsPort() throws {
        let preferences = SettingsArchive.Preferences(showWindowAtLaunch: false, notifyOnCrash: true, notifyOnStart: true, httpsPort: 8443)
        XCTAssertEqual(try JSONDecoder().decode(SettingsArchive.Preferences.self, from: JSONEncoder().encode(preferences)), preferences)
        XCTAssertNil(try JSONDecoder().decode(SettingsArchive.Preferences.self, from: Data("{}".utf8)).httpsPort)
    }
}
