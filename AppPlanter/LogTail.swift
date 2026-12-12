import Foundation

/// ログファイル（`~/.appplanter/logs/<名前>.log`）の末尾と、前回読んだところから後を読む。
///
/// エージェントが修正のたびにログ全体を読み直さずに済むよう、カーソル（実行の開始時刻 + バイト位置）を返す。
/// ログファイルは起動するたびに空にされ、50 MB で `.log.1` へ移される（`LogFileWriter`）。そのため、
/// 実行が変わった、またはファイルがカーソルより短くなったときは、カーソルを捨てて末尾から読み直す。
/// ファイルは書かれている最中に読むので、最後の行が途中で切れていることがある。
nonisolated enum LogTail {

    static let defaultMaxLines = 200
    static let maxLinesLimit = 2_000
    /// 1 回に返す量の上限。エージェントの文脈を埋め尽くさないため。
    static let defaultMaxBytes = 64 * 1024

    struct Cursor: Equatable {
        /// 実行の開始時刻（ミリ秒）。まだ実行していなければ 0。
        var run: Int64
        var offset: UInt64

        var text: String { "r\(run):\(offset)" }

        init(run: Int64, offset: UInt64) {
            self.run = run
            self.offset = offset
        }

        /// `r<run>:<offset>`。読めなければ nil（末尾から読む）。
        init?(text: String) {
            guard text.hasPrefix("r") else { return nil }
            let parts = text.dropFirst().split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2, let run = Int64(parts[0]), let offset = UInt64(parts[1]) else { return nil }
            self.init(run: run, offset: offset)
        }
    }

    struct Chunk: Equatable {
        var text: String
        var cursor: Cursor
        var reset: Bool
        var truncated: Bool
    }

    static func runKey(_ date: Date?) -> Int64 {
        date.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) } ?? 0
    }

    /// - Parameters:
    ///   - since: 前回返したカーソル。nil なら末尾から読む。
    ///   - grep: 大文字と小文字を区別しない正規表現。正規表現として読めなければ、そのままの文字列で探す。
    static func read(
        fileURL: URL,
        runStart: Date?,
        since: Cursor?,
        maxLines: Int = defaultMaxLines,
        maxBytes: Int = defaultMaxBytes,
        grep: String? = nil
    ) throws -> Chunk {
        let run = runKey(runStart)
        let lineLimit = min(max(maxLines, 1), maxLinesLimit)

        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            // まだ一度も起動していないアプリにはログファイルが無い。
            return Chunk(text: "", cursor: Cursor(run: run, offset: 0), reset: since != nil && since?.run != run, truncated: false)
        }
        defer { try? handle.close() }
        let size = try handle.seekToEnd()

        var start: UInt64
        var reset = false
        if let since, since.run == run, since.offset <= size {
            start = since.offset
        } else {
            reset = since != nil
            start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        }
        var truncated = false
        if size - start > UInt64(maxBytes) {
            start = size - UInt64(maxBytes)
            truncated = true
        }
        let startedMidFile = start > 0 && (since == nil || reset || truncated)

        try handle.seek(toOffset: start)
        let data = try handle.read(upToCount: Int(size - start)) ?? Data()

        var lines = String(decoding: data, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        // 途中から読んだときの最初の行は、行の頭が欠けているので捨てる。
        if startedMidFile, !lines.isEmpty {
            lines.removeFirst()
            truncated = true
        }
        // 末尾の改行の後ろにできる空の要素は行ではない。
        if lines.last == "" { lines.removeLast() }

        if let grep, !grep.isEmpty {
            lines = filter(lines, matching: grep)
        }
        if lines.count > lineLimit {
            lines = Array(lines.suffix(lineLimit))
            truncated = true
        }
        return Chunk(
            text: lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n",
            cursor: Cursor(run: run, offset: size),
            reset: reset,
            truncated: truncated
        )
    }

    static func filter(_ lines: [String], matching pattern: String) -> [String] {
        if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
            return lines.filter { line in
                regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
            }
        }
        return lines.filter { $0.range(of: pattern, options: .caseInsensitive) != nil }
    }
}

/// ログから見つけた URL を、エージェントに返す形にする。
///
/// ログの読み取りが OFF でも URL は返すが、ログの中の秘密（`?token=…` など）が URL に乗って渡らないよう、
/// ユーザー情報・クエリ・フラグメントを落とす。利用者が登録した URL は、そのまま返す。
nonisolated enum AgentURLDisclosure {
    static func url(_ url: String?, fromLog: Bool, logAccessEnabled: Bool) -> String? {
        guard let url, fromLog, !logAccessEnabled else { return url }
        // 解釈できない URL は、どこに何があるか分からないので返さない。
        guard var components = URLComponents(string: url) else { return nil }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        return components.string
    }
}
