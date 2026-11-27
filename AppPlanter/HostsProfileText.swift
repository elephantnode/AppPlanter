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

    /// アプリのドメイン欄（カンマか空白区切り）をホスト名の一覧にする。正規化と重複除去も行う。
    static func hostnames(fromList text: String) -> [String] {
        var seen = Set<String>()
        return text
            .split(whereSeparator: { $0 == "," || $0 == "、" || $0.isWhitespace })
            .map { HostnameValidator.normalizedHostname(String($0)) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
