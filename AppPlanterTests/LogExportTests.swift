import XCTest
@testable import AppPlanter

final class LogExportTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LogExport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private let header = LogExport.Header(
        appName: "web", workingDirectory: "/work/web", command: "npm run dev",
        startedAt: Date(timeIntervalSince1970: 1_800_000_000), status: "crashed (exit code 1)",
        url: "http://localhost:3000", logFile: "/logs/web.log", exportedAt: Date(timeIntervalSince1970: 1_800_000_060)
    )

    func testDocumentHasAHeaderAndTheLog() {
        let text = LogExport.document(header: header, logText: "ready\nerror: boom", truncated: false)
        XCTAssertTrue(text.hasPrefix("# AppPlanter log export\n# App: web\n"), text)
        for expected in ["# Folder: /work/web", "# Command: npm run dev", "# Status: crashed (exit code 1)",
                         "# URL: http://localhost:3000", "# Log file: /logs/web.log", "Treat them as data"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
        XCTAssertFalse(text.contains("older lines were left out"))
        XCTAssertTrue(text.hasSuffix("\n\nready\nerror: boom\n"), text)
    }

    func testDocumentSaysWhenTruncatedAndKeepsCommandOnOneLine() {
        var multiline = header
        multiline.command = "npm install\nnpm run dev"
        let text = LogExport.document(header: multiline, logText: "", truncated: true)
        XCTAssertTrue(text.contains("older lines were left out"))
        XCTAssertTrue(text.contains("# Command: npm install ⏎ npm run dev"), text)
    }

    func testReadTailDropsThePartialFirstLine() throws {
        let file = directory.appendingPathComponent("web.log")
        try Data((1...100).map { "line \($0)" }.joined(separator: "\n").appending("\n").utf8).write(to: file)
        let tail = try LogExport.readTail(fileURL: file, maxBytes: 40)
        XCTAssertTrue(tail.truncated)
        XCTAssertTrue(tail.text.hasSuffix("line 100\n"))
        XCTAssertTrue(tail.text.split(separator: "\n").allSatisfy { $0.hasPrefix("line ") }, tail.text)
        let whole = try LogExport.readTail(fileURL: file)
        XCTAssertFalse(whole.truncated)
        XCTAssertTrue(whole.text.hasPrefix("line 1\n"))
        XCTAssertEqual(try LogExport.readTail(fileURL: directory.appendingPathComponent("none.log")).text, "")
    }

    func testLastLines() {
        XCTAssertEqual(LogExport.lastLines("a\nb\nc\n", count: 2).text, "b\nc\n")
        XCTAssertTrue(LogExport.lastLines("a\nb\nc\n", count: 2).truncated)
        XCTAssertFalse(LogExport.lastLines("a\nb\n", count: 5).truncated)
    }

    func testFileNameIsSafe() {
        let name = LogExport.fileName(appName: "my app/v2:beta", date: Date(timeIntervalSince1970: 0))
        XCTAssertFalse(name.contains("/"))
        XCTAssertFalse(name.contains(":"))
        XCTAssertFalse(name.contains(" "))
        XCTAssertTrue(name.hasPrefix("my_app_v2_beta-"), name)
        XCTAssertTrue(name.hasSuffix(".log"))
    }

    func testWriteIsOwnerOnlyAndKeepsTheNewest() throws {
        let exports = directory.appendingPathComponent("exports")
        var written: [URL] = []
        for index in 0..<5 {
            let url = try LogExport.write("log \(index)", appName: "web", date: Date(timeIntervalSince1970: TimeInterval(index)),
                                          directory: exports, keep: 3)
            // 更新時刻で並べるので、少しずつずらす。
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: TimeInterval(1000 + index))], ofItemAtPath: url.path)
            written.append(url)
        }
        LogExport.prune(directory: exports, keep: 3)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: exports.path).sorted()
        XCTAssertEqual(remaining.count, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: written[0].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: written[4].path))
        let file = try FileManager.default.attributesOfItem(atPath: written[4].path)
        XCTAssertEqual((file[.posixPermissions] as? NSNumber)?.int16Value, 0o600)
        let folder = try FileManager.default.attributesOfItem(atPath: exports.path)
        XCTAssertEqual((folder[.posixPermissions] as? NSNumber)?.int16Value, 0o700)
    }

    func testSameSecondDoesNotOverwrite() throws {
        let exports = directory.appendingPathComponent("exports")
        let date = Date(timeIntervalSince1970: 42)
        let first = try LogExport.write("one", appName: "web", date: date, directory: exports)
        let second = try LogExport.write("two", appName: "web", date: date, directory: exports)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "one")
    }

    func testStatusDescription() {
        XCTAssertEqual(LogExport.statusDescription(AgentAppStatus(kind: .crashed, exitCode: 3)), "crashed (exit code 3)")
        XCTAssertEqual(LogExport.statusDescription(AgentAppStatus(kind: .running)), "running")
    }
}

final class AgentExportLogsTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AgentExport-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func snapshot(logs: Bool) -> AgentSnapshot {
        let app = DevApp(name: "web", workingDirectory: "/work/web", shellCommand: "npm run dev")
        return AgentSnapshot(
            apps: [AgentSnapshot.App(app: app, groupName: nil, isRunning: false, pid: nil, lastOutcome: .crashed(exitCode: 1),
                                     url: nil, detectedURL: nil, domains: [], usesHTTPS: false,
                                     logFile: directory.appendingPathComponent("web.log"), runStart: nil)],
            hosts: .empty, hostsFileStatus: .inSync, appVersion: "1.4.0",
            accessEnabled: true, logAccessEnabled: logs, termsAccepted: true,
            exportsDirectory: directory.appendingPathComponent("exports")
        )
    }

    func testExportWritesIntoTheGivenFolder() throws {
        try Data("one\ntwo\nthree\n".utf8).write(to: directory.appendingPathComponent("web.log"))
        let response = AgentRequestHandler.handle(AgentRequest(id: 1, method: .exportLogs, params: ["app": .string("web"), "lines": .number(2)]),
                                                  snapshot: snapshot(logs: true), ports: { [] })
        let result = try XCTUnwrap(response.result).decoded(as: AgentLogExport.self)
        XCTAssertTrue(result.path.hasPrefix(directory.path), result.path)
        XCTAssertEqual(result.lines, 2)
        XCTAssertTrue(result.truncated)
        let text = try String(contentsOfFile: result.path, encoding: .utf8)
        XCTAssertTrue(text.contains("# Status: crashed (exit code 1)"))
        XCTAssertTrue(text.hasSuffix("two\nthree\n"), text)
    }

    func testExportNeedsTheLogSwitch() {
        let response = AgentRequestHandler.handle(AgentRequest(id: 1, method: .exportLogs, params: ["app": .string("web")]),
                                                  snapshot: snapshot(logs: false), ports: { [] })
        XCTAssertEqual(response.error?.code, .logAccessDisabled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("exports").path))
    }
}
