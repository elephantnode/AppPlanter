import XCTest
@testable import AppPlanter

final class UTF8ChunkDecoderTests: XCTestCase {

    private let sample = "ascii é ➜ 日本語 🌱 end\n"

    /// 多バイト文字をどこで 2 つに分けても、元の文字列に戻る（以前は分かれた読み取り分がまるごと消えていた）。
    func testEverySplitPointRoundTrips() {
        let bytes = Array(sample.utf8)
        for split in 0...bytes.count {
            var decoder = UTF8ChunkDecoder()
            let text = decoder.decode(Data(bytes[..<split])) + decoder.decode(Data(bytes[split...])) + decoder.finish()
            XCTAssertEqual(text, sample, "split at \(split)")
        }
    }

    /// 1 バイトずつ届いても同じ。
    func testOneByteAtATime() {
        var decoder = UTF8ChunkDecoder()
        let text = sample.utf8.map { decoder.decode(Data([$0])) }.joined() + decoder.finish()
        XCTAssertEqual(text, sample)
    }

    /// 不正なバイトは捨てずに置換文字にする。途中で終わった文字は finish で出す。
    func testInvalidAndTruncatedBytes() {
        var decoder = UTF8ChunkDecoder()
        XCTAssertEqual(decoder.decode(Data([0x61, 0xFF, 0x62])), "a\u{FFFD}b")
        XCTAssertEqual(decoder.decode(Data([0xE6, 0x97])), "")
        XCTAssertEqual(decoder.finish(), "\u{FFFD}")
        XCTAssertEqual(decoder.finish(), "")
    }

    func testIncompleteSuffixLength() {
        XCTAssertEqual(UTF8ChunkDecoder.incompleteSuffixLength(of: []), 0)
        XCTAssertEqual(UTF8ChunkDecoder.incompleteSuffixLength(of: Array("a".utf8)), 0)
        XCTAssertEqual(UTF8ChunkDecoder.incompleteSuffixLength(of: [0x61, 0xE6]), 1)
        XCTAssertEqual(UTF8ChunkDecoder.incompleteSuffixLength(of: [0xE6, 0x97]), 2)
        XCTAssertEqual(UTF8ChunkDecoder.incompleteSuffixLength(of: Array("日".utf8)), 0)
        XCTAssertEqual(UTF8ChunkDecoder.incompleteSuffixLength(of: [0xF0, 0x9F, 0x8C]), 3)
    }
}

final class ProcessLogServiceTests: XCTestCase {

    func testAppendKeepsWholeLinesUnderTheLimit() {
        let line = String(repeating: "x", count: 99) + "\n"
        let log = (0..<3000).reduce("") { log, _ in ProcessLogService.append(line, to: log) }
        XCTAssertLessThanOrEqual(log.utf8.count, ProcessLogService.maxLogBytes + ProcessLogService.truncationNotice.utf8.count)
        XCTAssertTrue(log.hasPrefix(ProcessLogService.truncationNotice))
        XCTAssertTrue(log.dropFirst(ProcessLogService.truncationNotice.count).hasPrefix(line))
    }

    /// 上限を超えたら、上限ちょうどではなく 150 KB まで削る。上限に張り付いたログでも、
    /// 先頭が変わる（表示が全文を置き換える）のは 50 KB 届くごとに 1 回で済む。
    func testTrimLeavesRoomBeforeTheNextTrim() {
        let line = String(repeating: "x", count: 999) + "\n"
        var log = ""
        var trims = 0
        for _ in 0..<400 {
            let next = ProcessLogService.append(line, to: log)
            if !next.utf8.starts(with: log.utf8) { trims += 1 }
            log = next
        }
        // 400 KB を 1 KB ずつ。最初の削りが 200 KB を超えたとき、その後は約 50 KB ごとで、4 回前後。
        // 上限ちょうどまで削っていたころは、200 KB を超えた後の 200 回すべてで削っていた。
        XCTAssertGreaterThanOrEqual(trims, 3)
        XCTAssertLessThanOrEqual(trims, 5)
        XCTAssertLessThanOrEqual(log.utf8.count, ProcessLogService.maxLogBytes + ProcessLogService.truncationNotice.utf8.count)
    }
}

final class LogTextUpdateTests: XCTestCase {

    func testSameTextIsUnchanged() {
        XCTAssertEqual(LogTextUpdate.between("a\n", "a\n"), .unchanged)
        XCTAssertEqual(LogTextUpdate.between("", ""), .unchanged)
    }

    /// 前の内容で始まるなら、足りない分だけを足す（多バイト文字の境目も崩さない）。
    func testGrowingTextIsAppended() {
        XCTAssertEqual(LogTextUpdate.between("GET ➜ ", "GET ➜ 日本語 🌱\n"), .append("日本語 🌱\n"))
    }

    /// 古い行を捨てた、消した、最初の表示は、全文を置き換える。
    func testChangedHeadIsReplaced() {
        XCTAssertEqual(LogTextUpdate.between("a\nb\n", "b\nc\n"), .replace)
        XCTAssertEqual(LogTextUpdate.between("a\n", ""), .replace)
        XCTAssertEqual(LogTextUpdate.between("", "a\n"), .replace)
    }
}

final class OutputBufferTests: XCTestCase {

    /// 何回溜めても、受け取るまで予約は 1 つだけ。受け取った後は、次の分でまた 1 つ予約する。
    func testOnlyOneHandOffIsScheduledAtATime() {
        let buffer = OutputBuffer()
        XCTAssertTrue(buffer.append(Data("a".utf8)))
        XCTAssertFalse(buffer.append(Data("b".utf8)))
        XCTAssertFalse(buffer.append(Data("c".utf8)))
        XCTAssertEqual(buffer.take(), "abc")
        XCTAssertEqual(buffer.take(), "")
        XCTAssertTrue(buffer.append(Data("d".utf8)))
    }

    /// メインスレッドが追いつかなくても、溜める量は画面のログの上限まで。古い行から捨てる。
    func testBufferIsBounded() {
        let buffer = OutputBuffer()
        let line = Data((String(repeating: "x", count: 99) + "\n").utf8)
        for _ in 0..<10_000 { _ = buffer.append(line) }
        let text = buffer.take()
        XCTAssertLessThanOrEqual(text.utf8.count, ProcessLogService.maxLogBytes + ProcessLogService.truncationNotice.utf8.count)
        XCTAssertTrue(text.hasPrefix(ProcessLogService.truncationNotice))
    }

    /// 文字の途中で切れた読み取りも、つないで渡す。
    func testSplitCharactersAreJoined() {
        let buffer = OutputBuffer()
        let bytes = Array("日本語".utf8)
        _ = buffer.append(Data(bytes[..<4]))
        _ = buffer.append(Data(bytes[4...]))
        XCTAssertEqual(buffer.take(), "日本語")
    }

    /// 閉じた後に書いても落ちない（後片付けと、裏のスレッドの最後の書き込みが重なることがある）。
    func testWritingAfterCloseIsIgnored() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LogFileWriterTests-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = LogFileWriter(handle: try FileHandle(forWritingTo: url), url: url)
        writer.write(Data("kept\n".utf8))
        writer.close()
        writer.write(Data("dropped\n".utf8))
        writer.close()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "kept\n")
    }

    /// 上限を超えそうになったら 1 つ前の分を `.log.1` に移し、それより古い分は消す（PERF-02）。
    func testFileIsRotatedAtTheLimitAndKeepsOnlyOnePreviousFile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LogFileWriterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("app.log")
        let rotated = ProcessLogService.rotatedLogFileURL(for: url)
        XCTAssertEqual(rotated.lastPathComponent, "app.log.1")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let writer = LogFileWriter(handle: try FileHandle(forWritingTo: url), url: url, maxBytes: 10)

        writer.write(Data("aaaaaaaa\n".utf8))   // 9 バイト。上限内
        writer.write(Data("bbbbbbbb\n".utf8))   // 超えるので、a を移す
        writer.write(Data("cccccccc\n".utf8))   // 通知の行のあとなので超える。b を移し、a は消える
        writer.close()

        let notice = ProcessLogService.rotationNotice(rotatedFileName: "app.log.1")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), notice + "cccccccc\n")
        XCTAssertEqual(try String(contentsOf: rotated, encoding: .utf8), notice + "bbbbbbbb\n")
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(files, ["app.log", "app.log.1"])
    }

    /// 1 回の書き込みが上限より大きくても、空のファイルなら移さずにそのまま書く（書いた分を失わない）。
    func testAChunkLargerThanTheLimitIsStillWritten() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LogFileWriterTests-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: ProcessLogService.rotatedLogFileURL(for: url))
        }
        let writer = LogFileWriter(handle: try FileHandle(forWritingTo: url), url: url, maxBytes: 4)
        writer.write(Data("0123456789\n".utf8))
        writer.close()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "0123456789\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProcessLogService.rotatedLogFileURL(for: url).path))
    }
}

@MainActor
final class LogStoreTests: XCTestCase {

    /// 届いた分は溜めておき、まとめて 1 度だけ反映する。
    func testAppendIsBatchedUntilFlush() {
        let store = LogStore(flushInterval: .seconds(60))
        var changes = 0
        let subscription = store.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        let id = UUID()
        store.append("a", for: id)
        store.append("b", for: id)
        XCTAssertEqual(store.text(for: id), "")
        XCTAssertEqual(changes, 0)
        store.flush()
        XCTAssertEqual(store.text(for: id), "ab")
        XCTAssertEqual(changes, 1)
    }

    func testFlushHappensByItself() async throws {
        let store = LogStore(flushInterval: .milliseconds(10))
        let id = UUID()
        store.append("line\n", for: id)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.text(for: id), "line\n")
    }

    /// 消すときは、溜めている分も一緒に消す（消した直後に古い出力が戻ってこない）。
    func testClearDropsPendingText() {
        let store = LogStore(flushInterval: .seconds(60))
        let id = UUID()
        store.append("old", for: id)
        store.clear(id)
        store.flush()
        XCTAssertEqual(store.text(for: id), "")
        XCTAssertEqual(store.text(for: nil), "")
    }
}

/// 実際に /bin/zsh でコマンドを動かす。ログは一時フォルダに書き、通知は出さない。
@MainActor
final class ProcessManagerTests: XCTestCase {

    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ProcessManagerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeManager(maxLogFileBytes: Int = ProcessLogService.maxLogFileBytes) -> ProcessManager {
        ProcessManager(
            runtime: .testing(logDirectory: directory, maxLogFileBytes: maxLogFileBytes),
            logs: LogStore(flushInterval: .milliseconds(10))
        )
    }

    private func app(_ command: String) -> DevApp {
        DevApp(name: "test-\(UUID().uuidString.prefix(6))", workingDirectory: directory.path, shellCommand: command)
    }

    /// 条件が満たされるまで、メインアクターを譲りながら待つ。
    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("timed out") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func testOutputReachesTheLogAndTheFileIntact() async throws {
        let manager = makeManager()
        let app = app("printf 'é ➜ 日本語 🌱\\n'")
        manager.start(app: app)
        // 最後の改行が別の読み取りで届くこともあるので、改行まで含めて待つ。
        try await waitUntil { manager.logs.text(for: app.id).contains("é ➜ 日本語 🌱\n") }
        let fileURL = try XCTUnwrap(manager.logFileURL(for: app))
        try await waitUntil { ((try? String(contentsOf: fileURL, encoding: .utf8)) ?? "").contains("🌱") }
    }

    /// 停止の直後に起動し直し、その後で古いプロセスの後片付けが届いても、新しいプロセスは壊れない（ARC-02）。
    func testLateCleanupOfAnOldProcessLeavesTheNewOneAlone() async throws {
        let manager = makeManager()
        let app = app("i=0; while :; do i=$((i+1)); echo tick $i; sleep 0.05; done")
        manager.start(app: app)
        let oldPID = try XCTUnwrap(manager.launchedProcessID(for: app))
        try await waitUntil { manager.logs.text(for: app.id).contains("tick 2") }

        manager.stop(app: app)
        // メインアクターを譲らずに、古いプロセスが終わるのを待つ。後片付けはまだ届かない。
        let deadline = Date().addingTimeInterval(5)
        while manager.isRunning(app: app), Date() < deadline { usleep(10_000) }
        XCTAssertFalse(manager.isRunning(app: app))

        manager.start(app: app)
        let newPID = try XCTUnwrap(manager.launchedProcessID(for: app))
        XCTAssertNotEqual(newPID, oldPID)

        // ここで古いプロセスの後片付けが届く。新しいプロセスは動き続け、出力も届き続ける。
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(manager.isRunning(app: app))
        XCTAssertEqual(manager.launchedProcessID(for: app), newPID)
        XCTAssertEqual(manager.statusTextByAppID[app.id], "Running")
        let before = manager.logs.text(for: app.id)
        try await waitUntil { manager.logs.text(for: app.id) != before && manager.logs.text(for: app.id).contains("tick 3") }

        // 新しいプロセスも止められる。
        manager.stop(app: app)
        try await waitUntil { !manager.isRunning(app: app) && manager.statusTextByAppID[app.id] == "Stopped" }
    }

    /// 大量の出力でも、ファイルには 1 バイトも欠けずに全部書き、画面のログは上限に収まる。
    func testFloodOfOutputIsWrittenCompletelyAndShownWithinTheLimit() async throws {
        let manager = makeManager()
        // 1 行 15 バイト（「GET ➜ 日本語\n」）× 200,000 行 = 3,000,000 バイト。
        let app = app("yes 'GET ➜ 日本語' | head -n 200000")
        manager.start(app: app)
        try await waitUntil(20) { manager.statusTextByAppID[app.id] == "Stopped" }
        let fileURL = try XCTUnwrap(manager.logFileURL(for: app))
        let line = "GET ➜ 日本語\n"
        try await waitUntil {
            let text = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
            return text.components(separatedBy: line).count - 1 == 200_000
        }
        try await waitUntil { manager.logs.text(for: app.id).hasSuffix(line) }
        let shown = manager.logs.text(for: app.id)
        XCTAssertLessThanOrEqual(shown.utf8.count, ProcessLogService.maxLogBytes + ProcessLogService.truncationNotice.utf8.count)
        XCTAssertTrue(shown.hasPrefix(ProcessLogService.truncationNotice))
    }

    /// 出し続けるアプリでも、ログファイルは上限の 2 つ分ほどに収まる。次の起動では `.log.1` も消える（PERF-02）。
    func testLogFilesStayWithinTheLimitAndThePreviousFileIsRemovedOnRestart() async throws {
        let limit = 100_000
        let manager = makeManager(maxLogFileBytes: limit)
        // 1 行 17〜22 バイト × 100,000 行 ≒ 2 MB（上限の約 20 倍）。最後の行で書き終わりが分かる。
        let app = app("seq 1 100000 | sed 's/$/ ➜ 日本語/'")
        manager.start(app: app)
        try await waitUntil(20) { manager.statusTextByAppID[app.id] == "Stopped" }
        let fileURL = try XCTUnwrap(manager.logFileURL(for: app))
        let rotated = ProcessLogService.rotatedLogFileURL(for: fileURL)
        try await waitUntil(10) {
            let data = (try? Data(contentsOf: fileURL)) ?? Data()
            return String(decoding: data, as: UTF8.self).contains("\n100000 ➜ 日本語\n")
        }
        let size = { (url: URL) in ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int) ?? -1 }
        // 1 回の読み取りは上限を少しはみ出すことがある。
        XCTAssertLessThanOrEqual(size(fileURL), limit + 65_536)
        XCTAssertGreaterThan(size(rotated), 0)
        // 開発サーバーの出力が入るので、移した後のファイルも本人だけが読める（F4）。
        let mode = { (url: URL) in (((try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions]) as? Int) ?? -1) & 0o777 }
        XCTAssertEqual(mode(fileURL), 0o600)
        XCTAssertEqual(mode(rotated), 0o600)
        XCTAssertLessThanOrEqual(size(rotated), limit + 65_536)
        let notice = Data(ProcessLogService.rotationNotice(rotatedFileName: rotated.lastPathComponent).utf8)
        XCTAssertEqual(try Data(contentsOf: fileURL).prefix(notice.count), notice)
        // 1 つ前のファイルは 1 つだけ。
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasPrefix(fileURL.lastPathComponent) }
        XCTAssertEqual(files.sorted(), [fileURL.lastPathComponent, rotated.lastPathComponent])

        manager.start(app: app)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rotated.path))
        try await waitUntil(20) { manager.statusTextByAppID[app.id] == "Stopped" }
    }

    /// 落ちる直前の出力も、ログに残る。
    func testLastOutputBeforeExitIsKept() async throws {
        let manager = makeManager()
        let app = app("echo 'fatal: something broke'; exit 3")
        manager.start(app: app)
        try await waitUntil { manager.statusTextByAppID[app.id] == "Exited with code 3" }
        try await waitUntil { manager.logs.text(for: app.id).contains("fatal: something broke") }
    }
}
