import XCTest
@testable import AppPlanter

final class HTTPSRouteBuilderTests: XCTestCase {

    func testOnlyEnabledHTTPSDomainsGetRoutes() {
        let ids = (0..<4).map { _ in UUID() }
        let configuration = HostsConfiguration(appDomains: [
            AppDomainBinding(appID: ids[0], hostnames: ["A.test", "a2.test"], isEnabled: true, usesHTTPS: true),
            AppDomainBinding(appID: ids[1], hostnames: ["b.test"], isEnabled: false, usesHTTPS: true),
            AppDomainBinding(appID: ids[2], hostnames: ["c.test"], isEnabled: true, usesHTTPS: false),
            AppDomainBinding(appID: ids[3], hostnames: ["d.test"], isEnabled: true, usesHTTPS: true),
        ])
        let url = "http://localhost:3000"
        let routes = HTTPSRouteBuilder.routes(for: configuration, urlByAppID: [ids[0]: url, ids[1]: url, ids[2]: url], httpsPort: 443)
        let upstream = HTTPSRoute.upstream(hosts: ["::1", "127.0.0.1"], port: 3000)
        XCTAssertEqual(routes, ["a.test": upstream, "a2.test": upstream, "d.test": .unavailable(.noURL)])
    }

    /// ドットの無い名前は CA の範囲に入らないので、HTTPS の行き先も作らない（http のまま）。
    func testSingleLabelNamesGetNoRoute() {
        let id = UUID()
        let configuration = HostsConfiguration(appDomains: [
            AppDomainBinding(appID: id, hostnames: ["myapp", "myapp.test"], isEnabled: true, usesHTTPS: true),
        ])
        let routes = HTTPSRouteBuilder.routes(for: configuration, urlByAppID: [id: "http://localhost:3000"], httpsPort: 443)
        XCTAssertEqual(Array(routes.keys), ["myapp.test"])
    }

    func testRouteForURL() {
        func route(_ url: String?, _ port: UInt16 = 443) -> HTTPSRoute { HTTPSRouteBuilder.route(for: url, httpsPort: port) }
        XCTAssertEqual(route("http://127.0.0.1:8000/x"), .upstream(hosts: ["127.0.0.1"], port: 8000))
        XCTAssertEqual(route("http://[::1]:5173"), .upstream(hosts: ["::1"], port: 5173))
        XCTAssertEqual(route("http://localhost"), .upstream(hosts: ["::1", "127.0.0.1"], port: 80))
        XCTAssertEqual(route("https://localhost:3000"), .unavailable(.alreadyHTTPS))
        XCTAssertEqual(route("http://192.168.1.80:3000"), .unavailable(.notLocal))
        XCTAssertEqual(route("http://example.com"), .unavailable(.notLocal))
        XCTAssertEqual(route("http://localhost:8443", 8443), .unavailable(.loop))
        XCTAssertEqual(route("http://localhost:443"), .unavailable(.loop))
        XCTAssertEqual(route(nil), .unavailable(.noURL))
        XCTAssertEqual(route("http://localhost:99999"), .unavailable(.noURL))
        XCTAssertEqual(route("not a url"), .unavailable(.noURL))
    }

    func testSecureURL() {
        XCTAssertEqual(LocalURLRewriter.secureURL(from: "http://localhost:3000/admin?x=1", hostname: "myapp.test", port: 443), "https://myapp.test/admin?x=1")
        XCTAssertEqual(LocalURLRewriter.secureURL(from: "http://localhost:3000", hostname: "myapp.test", port: 8443), "https://myapp.test:8443")
        XCTAssertNil(LocalURLRewriter.secureURL(from: "https://localhost:3000", hostname: "myapp.test", port: 443))
        XCTAssertNil(LocalURLRewriter.secureURL(from: "http://example.com", hostname: "myapp.test", port: 443))
    }

    /// 古い設定には usesHTTPS が無い。OFF として読めること。
    func testOldBindingDecodesWithHTTPSOff() throws {
        let json = #"{"appID":"\#(UUID().uuidString)","hostnames":["a.test"],"isEnabled":true}"#
        let binding = try JSONDecoder().decode(AppDomainBinding.self, from: Data(json.utf8))
        XCTAssertFalse(binding.usesHTTPS)
        var on = binding
        on.usesHTTPS = true
        XCTAssertEqual(try JSONDecoder().decode(AppDomainBinding.self, from: JSONEncoder().encode(on)), on)
    }

    func testHTTPSDoesNotChangeHostsEntries() {
        let id = UUID()
        let off = HostsConfiguration(appDomains: [AppDomainBinding(appID: id, hostnames: ["a.test"], isEnabled: true)])
        let on = HostsConfigurationEditing.settingHTTPS(true, forApp: id, in: off)
        XCTAssertTrue(on.appDomains[0].usesHTTPS)
        XCTAssertEqual(HostsPlanBuilder.plan(for: on, unmanagedEntries: []), HostsPlanBuilder.plan(for: off, unmanagedEntries: []))
        // ドメインの編集でも設定を保つ。
        XCTAssertTrue(HostsConfigurationEditing.settingHostnames(["b.test"], forApp: id, in: on).appDomains[0].usesHTTPS)
    }

    /// 取り込みで HTTPS の設定は残るが、ドメインは OFF のまま入る。
    func testImportKeepsHTTPSButLeavesDomainOff() {
        let id = UUID()
        let incoming = HostsConfiguration(appDomains: [AppDomainBinding(appID: id, hostnames: ["a.test"], isEnabled: true, usesHTTPS: true)])
        let merged = SettingsBackup.mergingHosts(incoming, into: .empty, appIDRemap: [id: id], keepingAppIDs: [id]).configuration
        XCTAssertEqual(merged.appDomains, [AppDomainBinding(appID: id, hostnames: ["a.test"], isEnabled: false, usesHTTPS: true)])
    }
}
