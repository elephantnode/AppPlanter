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

    // MARK: - 一覧での入力

    private func pairs(_ rows: [HostsProfileText.Row]) -> [String] {
        rows.map { "\($0.address)|\($0.hostname)" }
    }

    /// テキストから一覧へは 1 行 1 ホスト名に分け、アドレスの無い行には 127.0.0.1 を入れる。
    func testRowsFromText() {
        let rows = HostsProfileText.rows(from: """
        # WordPress
        10.0.1.5 wp.test t1.wp.test   # 子サイト
        api.myapp.test

        ::1
        """)
        XCTAssertEqual(pairs(rows), ["10.0.1.5|wp.test", "10.0.1.5|t1.wp.test", "127.0.0.1|api.myapp.test", "::1|"])
        XCTAssertEqual(pairs(HostsProfileText.rows(from: " \n# only a comment")), ["|"])
    }

    func testTextFromRowsSkipsBlankRows() {
        let rows = [
            HostsProfileText.Row(address: "10.0.1.5", hostname: "wp.test"),
            HostsProfileText.Row(),
            HostsProfileText.Row(address: "", hostname: "api.myapp.test"),
        ]
        XCTAssertEqual(HostsProfileText.text(from: rows), "10.0.1.5 wp.test\napi.myapp.test")
    }

    /// 一覧の入力はテキストと同じ規則で確かめ、行番号は一覧の行に合わせる。
    func testParseRows() {
        let result = HostsProfileText.parse(rows: [
            .init(address: "10.0.1.5", hostname: "wp.test"),
            .init(),
            .init(address: "", hostname: "api.myapp.test"),
            .init(address: "10.0.1.999", hostname: "bad.test"),
            .init(address: "10.0.1.6", hostname: ""),
            .init(address: "10.0.1.7", hostname: "localhost"),
        ])
        XCTAssertEqual(result.entries, [entry("10.0.1.5", "wp.test"), entry("127.0.0.1", "api.myapp.test")])
        XCTAssertEqual(result.errors, [
            .init(line: 4, problem: .invalidAddress("10.0.1.999")),
            .init(line: 5, problem: .missingHostname),
            .init(line: 6, problem: .invalidHostname("localhost", .reserved)),
        ])
    }

    /// テキスト → 一覧 → テキストで、保存されるエントリは変わらない。
    func testRoundTripKeepsEntries() {
        let text = "10.0.1.5 wp.test t1.wp.test\napi.myapp.test\n::1 v6.test"
        let rows = HostsProfileText.rows(from: text)
        XCTAssertEqual(HostsProfileText.parse(rows: rows).entries, HostsProfileText.parse(text).entries)
        XCTAssertEqual(HostsProfileText.parse(HostsProfileText.text(from: rows)).entries, HostsProfileText.parse(text).entries)
    }
}
