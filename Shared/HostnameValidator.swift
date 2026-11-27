import Foundation

/// hosts に書くホスト名とアドレスの検証。
///
/// アプリ本体と権限ヘルパーの両方でコンパイルする。ヘルパーは受け取った値を
/// このルールで検証し直す — アプリ側の検証だけに頼ると、XPC で直接届いた値が
/// そのまま root で /etc/hosts に書かれてしまう。
/// 表示用の文言はアプリ側の拡張に置き、ここには判定だけを持つ。
nonisolated enum HostnameValidator {

    enum HostnameError: Error, Equatable {
        case empty
        case containsWhitespace
        /// `http://` やパスを含む。URL ごと貼り付けたケース。
        case looksLikeURL
        /// `host:3000` のようなポート指定。hosts はポートを扱えない。
        case containsPort
        case wildcard
        case tooLong
        /// 先頭・末尾のドットや `..`。
        case emptyLabel
        case labelTooLong
        case invalidCharacter
        case hyphenAtLabelEdge
        /// すべて数字のラベル。IP アドレスの書き間違いと区別できない。
        case numericOnly
        /// localhost などシステムの既定エントリ。上書きすると OS の動作を壊す。
        case reserved
    }

    enum Warning: Equatable {
        /// `.local` は mDNS（Bonjour）と衝突し、名前解決が数秒遅れることがある。
        case multicastDNS
        /// HSTS preload 済みの TLD。ブラウザが https を強制するので http の dev サーバーが開けない。
        case httpsOnlyTLD(String)
    }

    enum AddressFamily: Equatable {
        case ipv4
        case ipv6
    }

    static let reservedHostnames: Set<String> = [
        "localhost",
        "broadcasthost",
        "ip6-localhost",
        "ip6-loopback",
    ]

    /// TLD 全体が HSTS preload に入っているもの（主要なものだけ）。
    static let httpsOnlyTLDs: Set<String> = ["dev", "app", "page", "new", "day", "foo"]

    static let maxHostnameLength = 253
    static let maxLabelLength = 63

    /// 比較・保存用の正規形。前後の空白を落とし、小文字にする。
    static func normalizedHostname(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 妥当なら nil。
    static func hostnameError(for raw: String) -> HostnameError? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        if trimmed.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains) {
            return .containsWhitespace
        }
        if trimmed.contains("://") || trimmed.contains("/") { return .looksLikeURL }
        if trimmed.contains("*") { return .wildcard }
        if trimmed.contains(":") { return .containsPort }

        let hostname = trimmed.lowercased()
        guard hostname.utf8.count <= maxHostnameLength else { return .tooLong }

        let labels = hostname.split(separator: ".", omittingEmptySubsequences: false)
        var allNumeric = true
        for label in labels {
            guard !label.isEmpty else { return .emptyLabel }
            guard label.utf8.count <= maxLabelLength else { return .labelTooLong }
            // 英小文字・数字・ハイフンのみ。国際化ドメインは punycode（xn--）で書いてもらう。
            guard label.unicodeScalars.allSatisfy(isHostnameScalar) else { return .invalidCharacter }
            if label.hasPrefix("-") || label.hasSuffix("-") { return .hyphenAtLabelEdge }
            if !label.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }) {
                allNumeric = false
            }
        }
        if allNumeric { return .numericOnly }
        if reservedHostnames.contains(hostname) { return .reserved }
        return nil
    }

    /// 妥当なホスト名に対する注意。書き込みは止めない。
    static func warnings(forHostname raw: String) -> [Warning] {
        let hostname = normalizedHostname(raw)
        guard let tld = hostname.split(separator: ".").last.map(String.init), tld != hostname else {
            return []
        }
        if tld == "local" { return [.multicastDNS] }
        if httpsOnlyTLDs.contains(tld) { return [.httpsOnlyTLD(tld)] }
        return []
    }

    /// アドレスの正規形とアドレス族。解釈できなければ nil。
    ///
    /// IPv6 は表記揺れ（`::0001` と `::1` など）があるため、比較の前に必ずここを通す。
    /// ゾーン ID（`fe80::1%en0`）は hosts で扱いが環境依存なので受け付けない。
    static func canonicalAddress(_ raw: String) -> (address: String, family: AddressFamily)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("%") else { return nil }

        var ipv4 = in_addr()
        if inet_pton(AF_INET, trimmed, &ipv4) == 1 {
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &ipv4, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
            return (string(from: buffer), .ipv4)
        }

        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, trimmed, &ipv6) == 1 {
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &ipv6, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else { return nil }
            return (string(from: buffer), .ipv6)
        }
        return nil
    }

    /// 書き込める形に正規化したエントリ。ホスト名かアドレスが不正なら nil。
    static func normalizedEntry(_ entry: HostsEntry) -> HostsEntry? {
        guard hostnameError(for: entry.hostname) == nil,
              let address = canonicalAddress(entry.address) else { return nil }
        return HostsEntry(address: address.address, hostname: normalizedHostname(entry.hostname))
    }

    private static func isHostnameScalar(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "-"
    }

    private static func string(from buffer: [CChar]) -> String {
        buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }
}
