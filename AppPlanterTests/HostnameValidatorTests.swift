import XCTest
@testable import AppPlanter

final class HostnameValidatorTests: XCTestCase {

    // MARK: - hostnameError

    func testAcceptsTypicalLocalDomains() {
        for hostname in ["myapp.test", "t1.wp.proto", "api.localhost", "MyApp.Test", "a-b.test", "xn--eckwd4c7c.test", "myapp"] {
            XCTAssertNil(HostnameValidator.hostnameError(for: hostname), hostname)
        }
    }

    func testRejectsInvalidInput() {
        let cases: [(String, HostnameValidator.HostnameError)] = [
            ("", .empty),
            ("   ", .empty),
            ("my app.test", .containsWhitespace),
            ("a.test\nb.test", .containsWhitespace),
            ("http://myapp.test", .looksLikeURL),
            ("myapp.test/admin", .looksLikeURL),
            ("myapp.test:3000", .containsPort),
            ("*.myapp.test", .wildcard),
            (".myapp.test", .emptyLabel),
            ("myapp.test.", .emptyLabel),
            ("my..app", .emptyLabel),
            ("my_app.test", .invalidCharacter),
            ("マイアプリ.test", .invalidCharacter),
            ("-app.test", .hyphenAtLabelEdge),
            ("app-.test", .hyphenAtLabelEdge),
            ("127.0.0.1", .numericOnly),
            ("localhost", .reserved),
            ("BroadcastHost", .reserved),
            (String(repeating: "a", count: 64) + ".test", .labelTooLong),
            (Array(repeating: String(repeating: "a", count: 60), count: 5).joined(separator: "."), .tooLong),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(HostnameValidator.hostnameError(for: input), expected, input)
        }
    }

    func testNormalizesCaseAndWhitespace() {
        XCTAssertEqual(HostnameValidator.normalizedHostname("  MyApp.TEST "), "myapp.test")
    }

    // MARK: - warnings

    func testWarnsAboutLocalAndHSTSTLDs() {
        XCTAssertEqual(HostnameValidator.warnings(forHostname: "myapp.local"), [.multicastDNS])
        XCTAssertEqual(HostnameValidator.warnings(forHostname: "myapp.DEV"), [.httpsOnlyTLD("dev")])
        XCTAssertEqual(HostnameValidator.warnings(forHostname: "myapp.app"), [.httpsOnlyTLD("app")])
        XCTAssertEqual(HostnameValidator.warnings(forHostname: "myapp.test"), [])
        XCTAssertEqual(HostnameValidator.warnings(forHostname: "dev"), [])
    }

    // MARK: - canonicalAddress

    func testCanonicalizesAddresses() {
        XCTAssertEqual(HostnameValidator.canonicalAddress("127.0.0.1")?.address, "127.0.0.1")
        XCTAssertEqual(HostnameValidator.canonicalAddress("127.0.0.1")?.family, .ipv4)
        XCTAssertEqual(HostnameValidator.canonicalAddress(" ::0001 ")?.address, "::1")
        XCTAssertEqual(HostnameValidator.canonicalAddress("0:0:0:0:0:0:0:1")?.family, .ipv6)
    }

    func testRejectsInvalidAddresses() {
        for input in ["", "localhost", "127.1", "256.0.0.1", "fe80::1%en0", "127.0.0.1:3000", "::g"] {
            XCTAssertNil(HostnameValidator.canonicalAddress(input), input)
        }
    }

    func testNormalizedEntry() {
        XCTAssertEqual(
            HostnameValidator.normalizedEntry(HostsEntry(address: "::0001", hostname: "App.Test")),
            HostsEntry(address: "::1", hostname: "app.test")
        )
        XCTAssertNil(HostnameValidator.normalizedEntry(HostsEntry(address: "127.0.0.1", hostname: "localhost")))
        XCTAssertNil(HostnameValidator.normalizedEntry(HostsEntry(address: "nope", hostname: "app.test")))
    }
}
