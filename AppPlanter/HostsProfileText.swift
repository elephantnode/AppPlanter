import Foundation

/// プロファイルのエントリを、hosts と同じ書式のテキストで編集するための変換。
///
/// SwitchHosts / iHosts と同じく「1 行に アドレス ホスト名…」で書ける。ローカル開発が前提なので、
/// アドレスを省いてホスト名だけを書いた行は `127.0.0.1` に向ける。
nonisolated enum HostsProfileText {

    static let defaultAddress = "127.0.0.1"

    enum Problem: Equatable {
        /// アドレスだけでホスト名が無い行。
        case missingHostname
        /// 一覧の入力で、アドレスの欄に IP アドレスでないものがある。テキストでは起きない
        /// （先頭がアドレスでなければホスト名として読む）。
        case invalidAddress(String)
        case invalidHostname(String, HostnameValidator.HostnameError)
    }

    struct LineError: Equatable {
        /// 1 始まりの行番号。
        let line: Int
        let problem: Problem
    }

    struct Result: Equatable {
        let entries: [HostsEntry]
        let errors: [LineError]
        let warnings: [(hostname: String, warning: HostnameValidator.Warning)]

        static func == (lhs: Result, rhs: Result) -> Bool {
            lhs.entries == rhs.entries && lhs.errors == rhs.errors
                && lhs.warnings.map(\.hostname) == rhs.warnings.map(\.hostname)
                && lhs.warnings.map(\.warning) == rhs.warnings.map(\.warning)
        }
    }

    /// `#` 以降はコメント。空行は無視する。同じ組は 1 つにまとめる。
    static func parse(_ text: String) -> Result {
        var entries: [HostsEntry] = []
        var seen = Set<HostsEntry>()
        var errors: [LineError] = []
        var warnings: [(String, HostnameValidator.Warning)] = []
        var warned = Set<String>()

        for (index, rawLine) in text.components(separatedBy: .newlines).enumerated() {
            let content = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let tokens = content.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = tokens.first else { continue }

            let address: String
            let hostnames: [String]
            if let canonical = HostnameValidator.canonicalAddress(first) {
                address = canonical.address
                hostnames = Array(tokens.dropFirst())
            } else {
                address = defaultAddress
                hostnames = tokens
            }

            guard !hostnames.isEmpty else {
                errors.append(LineError(line: index + 1, problem: .missingHostname))
                continue
            }

            for hostname in hostnames {
                if let error = HostnameValidator.hostnameError(for: hostname) {
                    errors.append(LineError(line: index + 1, problem: .invalidHostname(hostname, error)))
                    continue
                }
                let normalized = HostnameValidator.normalizedHostname(hostname)
                let entry = HostsEntry(address: address, hostname: normalized)
                if seen.insert(entry).inserted { entries.append(entry) }
                if warned.insert(normalized).inserted {
                    warnings += HostnameValidator.warnings(forHostname: normalized).map { (normalized, $0) }
                }
            }
        }
        return Result(entries: entries, errors: errors, warnings: warnings)
    }

    /// 編集用のテキスト。同じアドレスが続く行はまとめず、1 行 1 ホスト名で書く。
    static func format(_ entries: [HostsEntry]) -> String {
        entries.map { "\($0.address) \($0.hostname)" }.joined(separator: "\n")
    }

    // MARK: - 一覧での入力

    /// 一覧の 1 行。ホスト名の欄に空白区切りで複数書いてもよい。
    struct Row: Identifiable, Equatable {
        let id: UUID
        var address: String
        var hostname: String

        init(id: UUID = UUID(), address: String = "", hostname: String = "") {
            self.id = id
            self.address = address
            self.hostname = hostname
        }

        var isBlank: Bool {
            address.trimmingCharacters(in: .whitespaces).isEmpty && hostname.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// テキストから一覧へ。1 行 1 ホスト名に分け、アドレスを省いた行には `127.0.0.1` を書き入れる。
    /// コメントは移らない（保存するエントリにもコメントは残らない）。空なら空行を 1 つ返す。
    static func rows(from text: String) -> [Row] {
        var rows: [Row] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let content = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let tokens = content.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = tokens.first else { continue }
            if HostnameValidator.canonicalAddress(first) != nil {
                let hostnames = tokens.dropFirst()
                if hostnames.isEmpty { rows.append(Row(address: first)) }
                rows += hostnames.map { Row(address: first, hostname: $0) }
            } else {
                rows += tokens.map { Row(address: defaultAddress, hostname: $0) }
            }
        }
        return rows.isEmpty ? [Row()] : rows
    }

    /// 一覧からテキストへ。空の行は書かない。
    static func text(from rows: [Row]) -> String {
        rows.filter { !$0.isBlank }.map(line(for:)).joined(separator: "\n")
    }

    /// 一覧の入力を確かめる。エラーの行番号は一覧の行番号（1 始まり）。
    ///
    /// 1 行を hosts の 1 行に直して `parse` に任せ、テキストと同じ規則で確かめる。
    /// アドレスの欄だけは、IP アドレスでなければホスト名として読まず、エラーにする。
    static func parse(rows: [Row]) -> Result {
        var addressErrors: [LineError] = []
        let lines = rows.enumerated().map { index, row -> String in
            let address = row.address.trimmingCharacters(in: .whitespaces)
            if !address.isEmpty, HostnameValidator.canonicalAddress(address) == nil {
                addressErrors.append(LineError(line: index + 1, problem: .invalidAddress(address)))
                return ""
            }
            return row.isBlank ? "" : line(for: row)
        }
        let result = parse(lines.joined(separator: "\n"))
        let errors = (addressErrors + result.errors).enumerated()
            .sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }
            .map(\.element)
        return Result(entries: result.entries, errors: errors, warnings: result.warnings)
    }

    private static func line(for row: Row) -> String {
        let address = row.address.trimmingCharacters(in: .whitespaces)
        let hostname = row.hostname.trimmingCharacters(in: .whitespaces)
        return address.isEmpty ? hostname : "\(address) \(hostname)"
    }

    /// アプリのドメイン欄（カンマか空白区切り）をホスト名の一覧にする。正規化と重複除去も行う。
    static func hostnames(fromList text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: { $0 == "," || $0 == "、" || $0.isWhitespace })
            .map { HostnameValidator.normalizedHostname(String($0)) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
