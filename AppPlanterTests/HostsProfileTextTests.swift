import XCTest
@testable import AppPlanter

final class HostsProfileTextTests: XCTestCase {

    private func entry(_ address: String, _ hostname: String) -> HostsEntry {
        HostsEntry(address: address, hostname: hostname)
    }

    func testParsesHostsSyntax() {
        let result = HostsProfileText.parse("""
        # WordPress
        127.0.0.1 wp.test t1.wp.test   # 子サイト
        ::1\twp.test

        """)
        XCTAssertEqual(result.entries, [entry("127.0.0.1", "wp.test"), entry("127.0.0.1", "t1.wp.test"), entry("::1", "wp.test")])
        XCTAssertEqual(result.errors, [])
    }

    /// アドレスを省いた行はループバックに向ける。
    func testHostnameOnlyLineUsesLoopback() {
        XCTAssertEqual(HostsProfileText.parse("MyApp.Test api.myapp.test").entries, [
            entry("127.0.0.1", "myapp.test"), entry("127.0.0.1", "api.myapp.test"),
        ])
    }

    func testReportsErrorsWithLineNumbers() {
        let result = HostsProfileText.parse("""
        127.0.0.1 ok.test
        127.0.0.1
        127.0.0.1 localhost my_app.test
        """)
        XCTAssertEqual(result.entries, [entry("127.0.0.1", "ok.test")])
        XCTAssertEqual(result.errors, [
            .init(line: 2, problem: .missingHostname),
            .init(line: 3, problem: .invalidHostname("localhost", .reserved)),
            .init(line: 3, problem: .invalidHostname("my_app.test", .invalidCharacter)),
        ])
    }

    func testDeduplicatesAndWarnsOnce() {
        let result = HostsProfileText.parse("a.local\n127.0.0.1 A.local")
        XCTAssertEqual(result.entries, [entry("127.0.0.1", "a.local")])
        XCTAssertEqual(result.warnings.map(\.hostname), ["a.local"])
        XCTAssertEqual(result.warnings.map(\.warning), [.multicastDNS])
    }

    func testFormatRoundTrips() {
        let entries = [entry("127.0.0.1", "a.test"), entry("::1", "a.test")]
        XCTAssertEqual(HostsProfileText.parse(HostsProfileText.format(entries)).entries, entries)
    }

    func testHostnameList() {
        XCTAssertEqual(HostsProfileText.hostnames(fromList: " MyApp.test, api.myapp.test  myapp.test、x.test "), [
            "myapp.test", "api.myapp.test", "x.test",
        ])
        XCTAssertEqual(HostsProfileText.hostnames(fromList: " , "), [])
    }
}
