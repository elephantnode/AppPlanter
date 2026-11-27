import Foundation

/// 1 つのホスト名の行き先。
nonisolated enum HTTPSRoute: Equatable {
    /// このマシンの開発サーバー。候補を順に試す。
    case upstream(hosts: [String], port: UInt16)
    case unavailable(Reason)

    enum Reason: Equatable {
        /// URL がまだ分からない（未起動で、ローカル URL も未設定）。
        case noURL
        /// 開発サーバー自身が HTTPS で動いている。
        case alreadyHTTPS
        /// このマシン以外を指す URL。外部への転送には使わせない。
        case notLocal
        /// AppPlanter の待ち受け自身を指す。
        case loop
    }
}

/// 設定と実行中の URL から、ホスト名ごとの行き先を決める。
nonisolated enum HTTPSRouteBuilder {

    static let defaultPort: UInt16 = 443

    /// - Parameter urlByAppID: 検出した URL か、設定済みのローカル URL。ドメインに差し替える前のもの。
    static func routes(
        for configuration: HostsConfiguration,
        urlByAppID: [UUID: String],
        httpsPort: UInt16
    ) -> [String: HTTPSRoute] {
        var routes: [String: HTTPSRoute] = [:]
        for binding in configuration.appDomains where binding.isEnabled && binding.usesHTTPS {
            let route = route(for: urlByAppID[binding.appID], httpsPort: httpsPort)
            // HTTPS にできない名前（ドットの無い名前）は CA の範囲に入らないので、http のままにする。
            for hostname in binding.hostnames.map(HostnameValidator.normalizedHostname)
            where routes[hostname] == nil && CertificateScope.isEligible(hostname) {
                routes[hostname] = route
            }
        }
        return routes
    }

    static func route(for urlString: String?, httpsPort: UInt16) -> HTTPSRoute {
        guard let urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines), !urlString.isEmpty,
              let components = URLComponents(string: urlString),
              let host = components.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
              let scheme = components.scheme?.lowercased() else {
            return .unavailable(.noURL)
        }
        guard LocalURLRewriter.loopbackHosts.contains(host) else { return .unavailable(.notLocal) }
        guard scheme == "http" else { return .unavailable(scheme == "https" ? .alreadyHTTPS : .noURL) }
        guard let port = UInt16(exactly: components.port ?? 80), port > 0 else { return .unavailable(.noURL) }
        guard port != httpsPort else { return .unavailable(.loop) }

        // localhost は hosts で書き換えられるので名前では引かない。順序はブラウザと同じ IPv6 から。
        switch host {
        case "127.0.0.1": return .upstream(hosts: ["127.0.0.1"], port: port)
        case "::1": return .upstream(hosts: ["::1"], port: port)
        default: return .upstream(hosts: ["::1", "127.0.0.1"], port: port)
        }
    }
}
