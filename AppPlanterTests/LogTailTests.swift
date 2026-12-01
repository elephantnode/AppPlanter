import XCTest
@testable import AppPlanter

final class LogTailTests: XCTestCase {

    private var directory: URL!
    private var file: URL!
    private let run = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("LogTail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("web.log")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ text: String) throws {
        try Data(text.utf8).write(to: file)
    }

    private func append(_ text: String) throws {
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func testMissingFileIsEmpty() throws {
        let chunk = try LogTail.read(fileURL: file, runStart: nil, since: nil)
        XCTAssertEqual(chunk.text, "")
        XCTAssertEqual(chunk.cursor, LogTail.Cursor(run: 0, offset: 0))
    }

    func testTailReturnsLastLines() throws {
        try write((1...10).map { "line \($0)" }.joined(separator: "\n") + "\n")
        let chunk = try LogTail.read(fileURL: file, runStart: run, since: nil, maxLines: 3)
        XCTAssertEqual(chunk.text, "line 8\nline 9\nline 10\n")
        XCTAssertTrue(chunk.truncated)
        XCTAssertFalse(chunk.reset)
    }

    func testSinceReturnsOnlyNewOutput() throws {
        try write("ready on http://localhost:3000\n")
        let first = try LogTail.read(fileURL: file, runStart: run, since: nil)
        try append("error: Cannot find module\n    at foo\n")
        let second = try LogTail.read(fileURL: file, runStart: run, since: first.cursor)
        XCTAssertEqual(second.text, "error: Cannot find module\n    at foo\n")
        XCTAssertFalse(second.reset)
        XCTAssertFalse(second.truncated)
        let third = try LogTail.read(fileURL: file, runStart: run, since: second.cursor)
        XCTAssertEqual(third.text, "")
    }

    func testNewRunResetsCursor() throws {
        try write("old run\n")
        let first = try LogTail.read(fileURL: file, runStart: run, since: nil)
        try write("new run\n")
        let chunk = try LogTail.read(fileURL: file, runStart: run.addingTimeInterval(60), since: first.cursor)
        XCTAssertTrue(chunk.reset)
        XCTAssertEqual(chunk.text, "new run\n")
    }

    func testShrunkFileResetsCursor() throws {
        try write(String(repeating: "x", count: 100) + "\n")
        let first = try LogTail.read(fileURL: file, runStart: run, since: nil)
        try write("rotated\n")   // .log.1 へ移した後の新しいファイル
        let chunk = try LogTail.read(fileURL: file, runStart: run, since: first.cursor)
        XCTAssertTrue(chunk.reset)
        XCTAssertEqual(chunk.text, "rotated\n")
    }

    func testByteLimitDropsPartialFirstLine() throws {
        try write((1...100).map { "line \($0)" }.joined(separator: "\n") + "\n")
        let chunk = try LogTail.read(fileURL: file, runStart: run, since: nil, maxBytes: 30)
        XCTAssertTrue(chunk.truncated)
        XCTAssertTrue(chunk.text.hasSuffix("line 100\n"))
        XCTAssertTrue(chunk.text.split(separator: "\n").allSatisfy { $0.hasPrefix("line ") }, chunk.text)
        XCTAssertLessThanOrEqual(chunk.text.utf8.count, 30)
    }

    func testSplitMultibyteCharacterDoesNotThrow() throws {
        try write("起動しました\nエラー\n")
        let chunk = try LogTail.read(fileURL: file, runStart: run, since: nil, maxBytes: 12)
        XCTAssertEqual(chunk.text, "エラー\n")
    }

    func testGrepIsCaseInsensitiveAndFallsBackToPlainText() throws {
        try write("info ok\nERROR one\nwarn [x\nerror two\n")
        XCTAssertEqual(try LogTail.read(fileURL: file, runStart: run, since: nil, grep: "error").text, "ERROR one\nerror two\n")
        XCTAssertEqual(try LogTail.read(fileURL: file, runStart: run, since: nil, grep: "[x").text, "warn [x\n")
    }

    func testCursorText() {
        let cursor = LogTail.Cursor(run: 12, offset: 345)
        XCTAssertEqual(LogTail.Cursor(text: cursor.text), cursor)
        XCTAssertNil(LogTail.Cursor(text: "12:345"))
        XCTAssertNil(LogTail.Cursor(text: "r12"))
    }
}
