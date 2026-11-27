import Foundation
import CryptoKit

/// /etc/hosts のテキスト操作。AppPlanter が書くのは開始・終了マーカーで囲った区画だけ。
///
/// 区画の外（手書きの行、コメント、Docker Desktop などが書いた区画、改行コード）は
/// 一切変えない。アプリ本体（照合・表示）と権限ヘルパー（書き込み）の両方でコンパイルする。
nonisolated enum HostsFileDocument {

    static let beginMarker = "# >>> AppPlanter managed block (do not edit) >>>"
    static let endMarker = "# <<< AppPlanter managed block <<<"

    enum BrokenReason: Equatable {
        case missingEnd
        case missingBegin
        case duplicated
        case endBeforeBegin
    }

    enum BlockState: Equatable {
        case absent
        /// マーカー行を含む行番号の範囲。
        case present(ClosedRange<Int>)
        case broken(BrokenReason)
    }

    enum EditError: Error, Equatable {
        /// マーカーが壊れている。どこまでが自分の区画か分からないので書き換えない。
        case brokenMarkers(BrokenReason)
    }

    // MARK: - 読み取り

    static func blockState(in text: String) -> BlockState {
        blockState(lines: lines(of: text))
    }

    /// 区画内のエントリ。マーカーが壊れていれば nil。
    static func managedEntries(in text: String) -> [HostsEntry]? {
        let lines = lines(of: text)
        switch blockState(lines: lines) {
        case .absent:
            return []
        case .present(let range):
            return entries(in: lines[range])
        case .broken:
            return nil
        }
    }

    /// 区画外のエントリ。マーカーが壊れている場合は、マーカー行以外をすべて区画外として返す。
    static func unmanagedEntries(in text: String) -> [HostsEntry] {
        let lines = lines(of: text)
        switch blockState(lines: lines) {
        case .present(let range):
            return entries(in: lines[..<range.lowerBound]) + entries(in: lines[(range.upperBound + 1)...])
        case .absent, .broken:
            return entries(in: lines[...])
        }
    }

    // MARK: - 書き換え

    /// 区画の中身を `entries` に置き換えたテキスト。`entries` が空なら区画ごと取り除く。
    ///
    /// 区画が無ければ末尾に足す。末尾に改行が無いファイルには、区画の前に改行を補う。
    static func replacingManagedBlock(in text: String, with entries: [HostsEntry]) throws(EditError) -> String {
        var lines = lines(of: text)
        let lineEnding = usesCRLF(text) ? "\r" : ""
        let block = entries.isEmpty ? [] : renderBlock(entries, carriageReturn: lineEnding)

        switch blockState(lines: lines) {
        case .broken(let reason):
            throw .brokenMarkers(reason)
        case .present(let range):
            lines.replaceSubrange(range, with: block)
        case .absent:
            guard !block.isEmpty else { return text }
            // components(separatedBy:) の最後の "" は「末尾に改行がある」ことを表す。
            if lines.last != "" { lines.append("") }
            lines.insert(contentsOf: block, at: lines.count - 1)
        }
        return lines.joined(separator: "\n")
    }

    static func removingManagedBlock(in text: String) throws(EditError) -> String {
        try replacingManagedBlock(in: text, with: [])
    }

    /// 区画のテキスト（マーカー行を含む）。末尾の改行は含まない。
    static func renderBlock(_ entries: [HostsEntry], carriageReturn: String = "") -> [String] {
        [beginMarker + carriageReturn]
            + entries.map { "\($0.address)\t\($0.hostname)" + carriageReturn }
            + [endMarker + carriageReturn]
    }

    /// 外部変更の検出に使う、ファイル内容のハッシュ（16 進小文字）。
    static func digest(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 内部

    /// "\n" で分割する。CRLF のファイルでは各行の末尾に "\r" が残り、そのまま書き戻せる。
    private static func lines(of text: String) -> [String] {
        text.components(separatedBy: "\n")
    }

    private static func usesCRLF(_ text: String) -> Bool {
        text.contains("\r\n")
    }

    private static func trimmed(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func blockState(lines: [String]) -> BlockState {
        let begins = lines.indices.filter { trimmed(lines[$0]) == beginMarker }
        let ends = lines.indices.filter { trimmed(lines[$0]) == endMarker }

        switch (begins.count, ends.count) {
        case (0, 0):
            return .absent
        case (1, 1):
            guard begins[0] < ends[0] else { return .broken(.endBeforeBegin) }
            return .present(begins[0]...ends[0])
        case (1, 0):
            return .broken(.missingEnd)
        case (0, 1):
            return .broken(.missingBegin)
        default:
            return .broken(.duplicated)
        }
    }

    /// hosts の行を 1 ホスト名ずつのエントリに分解する。コメントとマーカー行は無視する。
    ///
    /// アドレスは解釈できれば正規形に揃える。解釈できない行も、区画外の内容を
    /// 衝突検出に使えるよう、そのままの文字列で返す。
    private static func entries(in lines: ArraySlice<String>) -> [HostsEntry] {
        lines.flatMap { line -> [HostsEntry] in
            let content = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let fields = content.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
            guard fields.count >= 2 else { return [] }
            let rawAddress = String(fields[0])
            let address = HostnameValidator.canonicalAddress(rawAddress)?.address ?? rawAddress
            return fields.dropFirst().map {
                HostsEntry(address: address, hostname: HostnameValidator.normalizedHostname(String($0)))
            }
        }
    }
}
