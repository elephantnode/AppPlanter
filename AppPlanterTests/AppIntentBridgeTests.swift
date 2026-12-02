import XCTest
@testable import AppPlanter

@MainActor
final class AppIntentBridgeTests: XCTestCase {

    private let web = DevApp(name: "web", workingDirectory: "/w", shellCommand: "npm run dev")
    private let empty = DevApp(name: "notes", workingDirectory: "/n", shellCommand: "  ")

    private final class Recorder {
        var running: Set<UUID> = []
        var started: [String] = []
        var stopped: [String] = []
        var opened: [String] = []
    }

    private var urlKnown = false

    private func bridge(terms: Bool = true, recorder: Recorder, startWorks: Bool = true) -> AppIntentBridge {
        let bridge = AppIntentBridge()
        bridge.otherRunningCopy = { nil }
        let apps = [web, empty]
        bridge.connect(AppIntentBridge.Actions(
            apps: { apps },
            termsAccepted: { terms },
            isRunning: { recorder.running.contains($0.id) },
            start: { app in recorder.started.append(app.name); if startWorks { recorder.running.insert(app.id) } },
            stop: { app in recorder.stopped.append(app.name); recorder.running.remove(app.id) },
            openWhenReady: { app, onError in recorder.opened.append(app.name); if !self.urlKnown { onError("No URL configured.") } }
        ))
        return bridge
    }

    func testStartAndStop() async throws {
        let recorder = Recorder()
        let bridge = bridge(recorder: recorder)
        let value1 = try await bridge.start(web.id)
        XCTAssertEqual(value1, String(format: String(localized: "Started %@."), "web"))
        let value2 = try await bridge.start(web.id)
        XCTAssertEqual(value2, String(format: String(localized: "%@ is already running."), "web"))
        XCTAssertEqual(recorder.started, ["web"])
        let value3 = try await bridge.stop(web.id)
        XCTAssertEqual(value3, String(format: String(localized: "Stopped %@."), "web"))
        let value4 = try await bridge.stop(web.id)
        XCTAssertEqual(value4, String(format: String(localized: "%@ is not running."), "web"))
    }

    func testAppWithoutCommandIsNotStarted() async throws {
        let recorder = Recorder()
        let message = try await bridge(recorder: recorder).start(empty.id)
        XCTAssertEqual(message, String(format: String(localized: "%@ has no start command."), "notes"))
        XCTAssertTrue(recorder.started.isEmpty)
    }

    func testFailedStartIsReported() async throws {
        let message = try await bridge(recorder: Recorder(), startWorks: false).start(web.id)
        XCTAssertEqual(message, String(format: String(localized: "%@ could not start. See its log in AppPlanter."), "web"))
    }

    func testNothingHappensBeforeTheTermsAreAccepted() async {
        let recorder = Recorder()
        do {
            _ = try await bridge(terms: false, recorder: recorder).start(web.id)
            XCTFail("expected termsNotAccepted")
        } catch AppIntentBridge.Failure.termsNotAccepted {
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertTrue(recorder.started.isEmpty)
    }

    func testAnotherRunningCopyIsReported() async {
        let bridge = AppIntentBridge()
        bridge.otherRunningCopy = { "/Applications/AppPlanter.app" }
        do {
            _ = try await bridge.ready(timeout: .milliseconds(100))
            XCTFail("expected otherCopyRunning")
        } catch let failure as AppIntentBridge.Failure {
            XCTAssertEqual(failure, .otherCopyRunning(path: "/Applications/AppPlanter.app"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testNotConnectedTimesOut() async {
        do {
            let lonely = AppIntentBridge()
            lonely.otherRunningCopy = { nil }
            _ = try await lonely.ready(timeout: .milliseconds(200))
            XCTFail("expected notReady")
        } catch AppIntentBridge.Failure.notReady {
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testUnknownAppAndBrowserError() async throws {
        let bridge = bridge(recorder: Recorder())
        do {
            _ = try await bridge.start(UUID())
            XCTFail("expected appNotFound")
        } catch AppIntentBridge.Failure.appNotFound {
        } catch {
            XCTFail("unexpected \(error)")
        }
        // 止まっているアプリは開かない。
        let stoppedMessage = try await bridge.openInBrowser(web.id)
        XCTAssertEqual(stoppedMessage, String(format: String(localized: "%@ is not running. Start it first, or use Start and Open App."), "web"))
        _ = try await bridge.start(web.id)
        let value5 = try await bridge.openInBrowser(web.id)
        XCTAssertEqual(value5, "No URL configured.")
    }

    func testStartAndOpenStartsThenWaitsToOpen() async throws {
        let recorder = Recorder()
        urlKnown = true
        let bridge = bridge(recorder: recorder)
        let message = try await bridge.startAndOpen(web.id)
        XCTAssertEqual(recorder.started, ["web"])
        XCTAssertEqual(recorder.opened, ["web"])
        XCTAssertEqual(message, String(format: String(localized: "Starting %@. It opens in the browser as soon as it answers."), "web"))
        // すでに動いていれば、もう一度起動しない。
        _ = try await bridge.startAndOpen(web.id)
        XCTAssertEqual(recorder.started, ["web"])
        XCTAssertEqual(recorder.opened, ["web", "web"])
    }

    func testEntitiesListTheRegisteredApps() async throws {
        let entities = try await bridge(recorder: Recorder()).entities()
        XCTAssertEqual(entities.map(\.name), ["web", "notes"])
    }
}
