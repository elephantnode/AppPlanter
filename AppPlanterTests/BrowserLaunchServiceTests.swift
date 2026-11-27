import XCTest
import Network
@testable import AppPlanter

@MainActor
final class BrowserLaunchServiceTests: XCTestCase {
    func testReadiness() {
        func readiness(_ detected: String?, _ configured: String?) -> BrowserLaunchPolicy.Readiness {
            BrowserLaunchPolicy.readiness(detectedURL: detected, configuredURL: configured)
        }
        XCTAssertEqual(readiness(nil, nil), .unknown)
        XCTAssertEqual(readiness("", "  "), .unknown)
        XCTAssertEqual(readiness("http://localhost:3000/", "http://localhost:4000"), .whenListening(port: 3000))
        XCTAssertEqual(readiness(nil, "http://127.0.0.1:4000/a"), .whenListening(port: 4000))
        XCTAssertEqual(readiness(nil, "http://[::1]:4000"), .whenListening(port: 4000))
        XCTAssertEqual(readiness(nil, "http://localhost"), .whenListening(port: 80))
        // ループバック以外には接続を試みない。
        XCTAssertEqual(readiness("http://192.168.1.5:3000", nil), .now)
        XCTAssertEqual(readiness(nil, "https://example.com"), .afterGrace)
        XCTAssertEqual(readiness(nil, "http://localhost:99999"), .afterGrace)
    }

    private final class World {
        var processID: Int? = 1
        var detected: String?
        var configured: String?
        var opened = 0
        var timedOut = 0
    }

    private func launch(_ world: World, timeout: Duration = .seconds(5), grace: Duration = .milliseconds(20),
                        isListening: @escaping @Sendable (UInt16) async -> Bool = { _ in true }) -> Task<Void, Never> {
        BrowserLaunchService(interval: .milliseconds(5), grace: grace, timeout: timeout, isListening: isListening).openWhenReady(
            appID: UUID(), snapshot: { .init(processID: world.processID, detectedURL: world.detected, configuredURL: world.configured) },
            open: { world.opened += 1 }, onTimeout: { world.timedOut += 1 })
    }

    func testWaitsForTheURLThenOpensOnce() async throws {
        let world = World()
        let task = launch(world)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(world.opened, 0)
        world.detected = "http://localhost:3000"
        await task.value
        XCTAssertEqual(world.opened, 1)
    }

    func testDoesNotOpenUntilListening() async {
        let world = World()
        world.detected = "http://localhost:3000"
        await launch(world, timeout: .milliseconds(60), isListening: { _ in false }).value
        XCTAssertEqual(world.opened, 0)
        XCTAssertEqual(world.timedOut, 1)
    }

    func testStoppedOrRestartedProcessOpensNothing() async throws {
        for replacement in [nil, 2] {
            let world = World()
            let task = launch(world)
            try await Task.sleep(for: .milliseconds(20))
            world.processID = replacement
            world.detected = "http://localhost:3000"
            await task.value
            XCTAssertEqual(world.opened, 0)
            XCTAssertEqual(world.timedOut, 0)
        }
    }

    func testFailedStartOpensNothing() async {
        let world = World()
        world.processID = nil
        world.configured = "http://localhost:3000"
        await launch(world).value
        XCTAssertEqual(world.opened, 0)
    }

    func testNonLoopbackURLOpensAfterGrace() async {
        let world = World()
        world.configured = "https://example.com"
        await launch(world, isListening: { _ in XCTFail("must not probe"); return false }).value
        XCTAssertEqual(world.opened, 1)
    }

    func testSecondRequestCancelsTheFirst() async {
        let service = BrowserLaunchService(interval: .milliseconds(5), timeout: .seconds(5), isListening: { _ in true })
        let id = UUID(), world = World()
        let first = service.openWhenReady(appID: id, snapshot: { .init(processID: 1, detectedURL: world.detected, configuredURL: nil) },
                                          open: { world.opened += 1 }, onTimeout: {})
        world.detected = "http://localhost:3000"
        let second = service.openWhenReady(appID: id, snapshot: { .init(processID: 1, detectedURL: world.detected, configuredURL: nil) },
                                           open: { world.opened += 1 }, onTimeout: {})
        await first.value
        await second.value
        XCTAssertEqual(world.opened, 1)
    }

    func testProbeFindsRealListenerOnEitherFamily() async throws {
        for host in [NWEndpoint.Host("127.0.0.1"), "::1"] {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: host, port: .any)
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { $0.cancel() }
            let ready = expectation(description: "listening")
            listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
            listener.start(queue: .global())
            await fulfillment(of: [ready], timeout: 5)
            let port = try XCTUnwrap(listener.port?.rawValue)
            let found = await LocalPortProbe.isListening(port: port)
            XCTAssertTrue(found)
            listener.cancel()
            try await Task.sleep(for: .milliseconds(200))
            let afterClose = await LocalPortProbe.isListening(port: port)
            XCTAssertFalse(afterClose)
        }
    }
}
