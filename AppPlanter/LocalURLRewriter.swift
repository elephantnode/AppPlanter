import Foundation

/// ローカル URL のホスト部分を、アプリに付けたドメインへ差し替える。
///
/// 例: `http://localhost:3000/admin` → `http://myapp.test:3000/admin`。
/// ポートやパスはそのまま残す（hosts はポートを扱えないため、ポートは URL 側に残す必要がある）。
nonisolated enum LocalURLRewriter {

    /// 差し替えてよいホスト。これ以外（すでに独自ドメインを書いている URL など）は触らない。
    static let loopbackHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "0.0.0.0"]

    /// 差し替えた URL。対象外なら nil。
    static func rewrite(_ urlString: String, toHost hostname: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              loopbackHosts.contains(host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))),
              HostnameValidator.hostnameError(for: hostname) == nil else {
            return nil
        }
        components.host = HostnameValidator.normalizedHostname(hostname)
        return components.string
    }

    /// HTTPS で開く URL。443 番ならポートを書かない。
    static func secureURL(hostname: String, port: UInt16) -> String {
        let host = HostnameValidator.normalizedHostname(hostname)
        return port == HTTPSRouteBuilder.defaultPort ? "https://\(host)" : "https://\(host):\(port)"
    }

    /// 元の URL のパスとクエリを引き継いだ、HTTPS で開く URL。
    ///
    /// 例: `http://localhost:3000/admin` → `https://myapp.test/admin`。対象外なら nil。
    static func secureURL(from urlString: String, hostname: String, port: UInt16) -> String? {
        guard let rewritten = rewrite(urlString, toHost: hostname),
              var components = URLComponents(string: rewritten),
              components.scheme?.lowercased() == "http" else { return nil }
        components.scheme = "https"
        components.port = port == HTTPSRouteBuilder.defaultPort ? nil : Int(port)
        return components.string
    }
}
