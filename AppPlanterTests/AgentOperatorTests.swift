import XCTest
@testable import AppPlanter

@MainActor
final class AgentOperatorTests: XCTestCase {

    private var directory: URL!
    private var manager: ProcessManager!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AgentOperator-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        manager = ProcessManager(runtime: .testing(logDirectory: directory), logs: LogStore(flushInterval: .milliseconds(10)))
    }

    override func tearDown() async throws {
        manager.terminateAll()
        try? await Task.sleep(for: .milliseconds(200))
        try? FileManager.default.removeItem(at: directory)
    }

    private func app(_ command: String, url: String? = nil) -> DevApp {
        DevApp(name: "op-\(UUID().uuidString.prefix(6))", workingDirectory: directory.path, shellCommand: command, localURL: url)
    }

    private func environment(ports: [PortInfo] = [], listening: Bool = true, logAccess: Bool = true,
                             onStart: @escaping () -> Void = {}) -> AgentOperator.Environment {
        let manager = manager!
        return AgentOperator.Environment(
            isRunning: { manager.isRunning(app: $0) },
            processID: { manager.launchedProcessID(for: $0) },
            detectedURL: { manager.detectedURLByAppID[$0.id] },
            lastDetectedPort: { manager.lastDetectedPortByAppID[$0.id] },
            start: { onStart(); manager.start(app: $0) },
            stop: { manager.stop(app: $0) },
            lastOutcome: { manager.lastOutcomeByAppID[$0.id] },
            logFile: { manager.expectedLogFileURL(for: $0) },
            runStart: { manager.runStartDate(for: $0) },
            logAccessEnabled: { logAccess },
            describe: { app in
                AgentApp(id: app.id.uuidString, name: app.name, workingDirectory: app.workingDirectory,
                         status: ProcessRunOutcome.status(isRunning: manager.isRunning(app: app), last: manager.lastOutcomeByAppID[app.id]),
                         domains: [], usesHTTPS: false, logFile: "")
            },
            openURL: { manager.resolvedURL(for: $0) },
            listeningPorts: { ports },
            isListening: { _ in listening },
            editors: { [] },
            openInEditor: { _, _, _ in },
            openInTerminal: { _, _ in },
            openInBrowser: { _, onError in onError("No URL configured.") },
            hostsAvailable: { false },
            hasDomain: { _ in false },
            profiles: { [] },
            setDomain: { _, _ in nil },
            setProfile: { _, _ in nil },
            pollInterval: .milliseconds(50),
            stopTimeout: 5
        )
    }

    func testStartWaitsUntilTheServerAnswers() async throws {
        let target = app("echo 'Local: http://localhost:45671'; sleep 30")
        let result = try await AgentOperator(environment: environment()).start(target, wait: true, timeout: 10)
        XCTAssertEqual(result.ready, true)
        XCTAssertEqual(result.app?.status.kind, .running)
        XCTAssertEqual(result.url, "http://localhost:45671")
        XCTAssertEqual(manager.lastDetectedPortByAppID[target.id], 45671)
    }

    func testStartReportsACrashWithTheLogTail() async throws {
        let target = app("echo 'Error: Cannot find module next'; exit 3")
        let result = try await AgentOperator(environment: environment()).start(target, wait: true, timeout: 10)
        XCTAssertEqual(result.ready, false)
        XCTAssertEqual(result.app?.status, AgentAppStatus(kind: .crashed, exitCode: 3))
        XCTAssertTrue(result.note?.contains("exited with code 3") == true, result.note ?? "")
        XCTAssertTrue(result.logTail?.contains("Cannot find module next") == true, result.logTail ?? "")
    }

    func testStartLeavesOutTheLogWhenReadingLogsIsOff() async throws {
        let target = app("echo 'SECRET-IN-LOG'; exit 3")
        let result = try await AgentOperator(environment: environment(logAccess: false)).start(target, wait: true, timeout: 10)
        XCTAssertNil(result.logTail)
        XCTAssertTrue(result.note?.contains("exited with code 3") == true, result.note ?? "")
        XCTAssertTrue(result.note?.contains("Allow reading logs") == true, result.note ?? "")
        let encoded = try JSONValue.encoding(result).prettyPrinted()
        XCTAssertFalse(encoded.contains("SECRET-IN-LOG"), encoded)
    }

    func testRestartLeavesOutTheLogWhenReadingLogsIsOff() async throws {
        let target = app("echo 'SECRET-IN-LOG'; exit 4")
        let result = try await AgentOperator(environment: environment(logAccess: false)).restart(target, wait: true, timeout: 10)
        XCTAssertNil(result.logTail)
        XCTAssertTrue(result.note?.contains("exited with code 4") == true, result.note ?? "")
    }

    func testDetectedURLHidesItsSecretsWhenReadingLogsIsOff() async throws {
        let target = app("echo 'Local: http://localhost:45676/lab?token=SECRET-IN-LOG'; sleep 30")
        let result = try await AgentOperator(environment: environment(logAccess: false)).start(target, wait: true, timeout: 10)
        XCTAssertEqual(result.url, "http://localhost:45676/lab")
    }

    func testBrowserFailureDoesNotQuoteTheDetectedURLWhenReadingLogsIsOff() {
        let target = app("sleep 1")
        var env = environment(logAccess: false)
        env.detectedURL = { _ in "http://localhost:x?token=SECRET-IN-LOG" }
        env.openInBrowser = { _, onError in onError("Invalid URL format. http://localhost:x?token=SECRET-IN-LOG") }
        XCTAssertThrowsError(try AgentOperator(environment: env).openInBrowser(target)) {
            XCTAssertFalse(($0 as? AgentError)?.message.contains("SECRET-IN-LOG") ?? true)
        }
    }

    func testStartTimesOutWhenTheServerNeverAnswers() async throws {
        let target = app("echo 'Local: http://localhost:45672'; sleep 30")
        let result = try await AgentOperator(environment: environment(listening: false)).start(target, wait: true, timeout: 1)
        XCTAssertEqual(result.ready, false)
        XCTAssertEqual(result.app?.status.kind, .running)
    }

    func testPortInUseRefusesToStart() async {
        var started = false
        let blocker = PortInfo(port: 45673, pid: 999_999, processGroupID: 999_999, processName: "ruby", commandLine: "rails s")
        let target = app("sleep 30", url: "http://localhost:45673")
        do {
            _ = try await AgentOperator(environment: environment(ports: [blocker], onStart: { started = true }))
                .start(target, wait: true, timeout: 5)
            XCTFail("expected portInUse")
        } catch {
            XCTAssertEqual(error.code, .portInUse)
            XCTAssertTrue(error.message.contains("ruby"), error.message)
        }
        XCTAssertFalse(started)
        XCTAssertFalse(manager.isRunning(app: target))
    }

    func testPortInUseByAnEarlierCopyOfTheAppSaysSo() async {
        let blocker = PortInfo(port: 45675, pid: 999_998, processGroupID: 999_998, processName: "node", commandLine: "next dev")
        let target = app("sleep 30", url: "http://localhost:45675")
        var env = environment(ports: [blocker])
        let folder = directory.path
        env.workingDirectory = { _ in folder }
        do {
            _ = try await AgentOperator(environment: env).start(target, wait: true, timeout: 5)
            XCTFail("expected portInUse")
        } catch {
            XCTAssertEqual(error.code, .portInUse)
            XCTAssertTrue(error.message.contains("request_stop_process"), error.message)
        }
    }

    func testAlreadyRunningIsNotStartedTwice() async throws {
        let target = app("sleep 30")
        manager.start(app: target)
        let pid = manager.launchedProcessID(for: target)
        let result = try await AgentOperator(environment: environment()).start(target, wait: true, timeout: 5)
        XCTAssertNil(result.ready)
        XCTAssertEqual(manager.launchedProcessID(for: target), pid)
    }

    func testStopWaitsUntilStopped() async throws {
        let target = app("sleep 30")
        manager.start(app: target)
        XCTAssertTrue(manager.isRunning(app: target))
        let result = await AgentOperator(environment: environment()).stop(target, wait: true)
        XCTAssertFalse(manager.isRunning(app: target))
        XCTAssertEqual(result.app?.status.kind, .stopped)
    }

    func testRestartGivesANewProcess() async throws {
        let target = app("echo 'Local: http://localhost:45674'; sleep 30")
        manager.start(app: target)
        let before = manager.launchedProcessID(for: target)
        let result = try await AgentOperator(environment: environment()).restart(target, wait: true, timeout: 10)
        XCTAssertEqual(result.ready, true)
        XCTAssertNotNil(manager.launchedProcessID(for: target))
        XCTAssertNotEqual(manager.launchedProcessID(for: target), before)
    }

    func testOpenErrorsBecomeFailures() {
        let operator_ = AgentOperator(environment: environment())
        XCTAssertThrowsError(try operator_.openInBrowser(app("sleep 1"))) { XCTAssertEqual(($0 as? AgentError)?.code, .failed) }
        XCTAssertThrowsError(try operator_.openInEditor(app("sleep 1"), editorName: nil)) { XCTAssertEqual(($0 as? AgentError)?.code, .failed) }
    }

    func testHostsNeedsADomainAndTheHelper() async {
        let operator_ = AgentOperator(environment: environment())
        do {
            _ = try await operator_.setDomain(app("sleep 1"), enabled: true)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error.code, .failed)
        }
        do {
            _ = try await operator_.setProfile("nope", enabled: true)
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error.code, .failed)
        }
    }

    func testHostsFailureMessages() {
        XCTAssertTrue(AgentOperator.error(for: .notConfirmed).message.contains("declined"))
        XCTAssertTrue(AgentOperator.error(for: .outOfSync).message.contains("Reapply"))
    }
}
