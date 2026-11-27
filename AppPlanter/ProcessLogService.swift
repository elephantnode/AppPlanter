import Foundation

nonisolated enum ProcessLogService {
    static let maxLogBytes = 200_000

    static func logFileName(for appName: String) -> String {
        let safe = appName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return "\(safe).log"
    }

    /// 末尾に足し、上限を超えたら古い行から捨てる（行の途中では切らない）。
    static func append(_ text: String, to existing: String) -> String {
        var merged = existing + text
        guard merged.utf8.count > maxLogBytes else { return merged }

        let excess = merged.utf8.count - maxLogBytes
        var idx = merged.utf8.index(merged.utf8.startIndex, offsetBy: excess)
        if let newline = merged[idx...].firstIndex(of: "\n") {
            idx = merged.utf8.index(after: newline)
        }

        merged = truncationNotice + merged[idx...]
        return merged
    }

    /// 古いログを捨てたことを示す先頭の行。
    static var truncationNotice: String {
        String(localized: "[... Older log lines were removed ...]") + "\n"
    }

    static func systemLine(_ line: String) -> String {
        line + "\n"
    }
}

/// パイプから届くバイト列を、文字の途中で切らずに文字列にする。
///
/// パイプの読み取りは文字の境目を知らないので、日本語や絵文字、Vite の `➜` のような多バイト文字が
/// 2 回の読み取りに分かれて届く。そのまま `String(data:encoding:)` に渡すと nil になり、
/// その読み取り分がまるごと消えていた。末尾の不完全な文字は次の読み取りに持ち越す。
/// UTF-8 として不正なバイトは捨てずに置換文字（U+FFFD）にする。
nonisolated struct UTF8ChunkDecoder {
    private var carry: [UInt8] = []

    mutating func decode(_ chunk: Data) -> String {
        var bytes = carry + chunk
        let keep = Self.incompleteSuffixLength(of: bytes)
        carry = Array(bytes.suffix(keep))
        bytes.removeLast(keep)
        return String(decoding: bytes, as: UTF8.self)
    }

    /// 出力が終わったときに、持ち越していたバイトを（不完全なら置換文字として）出す。
    mutating func finish() -> String {
        defer { carry = [] }
        return String(decoding: carry, as: UTF8.self)
    }

    /// 末尾で途中になっている UTF-8 の 1 文字分のバイト数。途中でなければ 0。
    static func incompleteSuffixLength(of bytes: [UInt8]) -> Int {
        guard !bytes.isEmpty else { return 0 }
        // 先頭バイトを探して、最大 3 バイトさかのぼる。
        for back in 1...min(3, bytes.count) {
            let byte = bytes[bytes.count - back]
            if byte & 0xC0 == 0x80 { continue }   // 継続バイト
            let length: Int
            switch byte {
            case 0x00...0x7F: length = 1
            case 0xC0...0xDF: length = 2
            case 0xE0...0xEF: length = 3
            case 0xF0...0xF7: length = 4
            default: return 0                      // 不正な先頭バイト。置換文字にさせる
            }
            return length > back ? back : 0
        }
        return 0
    }
}
