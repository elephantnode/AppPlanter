import XCTest
@testable import AppPlanter

final class HostsHelperPolicyTests: XCTestCase {

    /// 標準ユーザーが書けるのは、この Mac と手元のネットワークのアドレスだけ。
    func testLocalAddresses() {
        for address in ["127.0.0.1", "127.1.2.3", "10.0.0.5", "172.16.0.1", "172.31.255.255", "192.168.1.10",
                        "169.254.10.1", "::1", "fd12:3456::1", "fc00::1", "fe80::1", "::ffff:192.168.1.10", " 127.0.0.1 "] {
            XCTAssertTrue(HostsHelperPolicy.isLocalAddress(address), address)
        }
    }

    /// 公開アドレスと、名前を潰す用途になる 0.0.0.0 / :: は含めない。
    func testNonLocalAddresses() {
        for address in ["8.8.8.8", "203.0.113.5", "172.15.0.1", "172.32.0.1", "192.169.0.1", "11.0.0.1",
                        "0.0.0.0", "::", "2001:db8::1", "::ffff:8.8.8.8", "fe80::1%en0", "not-an-address", ""] {
            XCTAssertFalse(HostsHelperPolicy.isLocalAddress(address), address)
        }
    }

    /// 標準ユーザーが書ける名前は、開発用に予約された名前だけ。
    func testDevelopmentHostnames() {
        for name in ["myapp.test", "API.MyApp.Test", "myapp.test.", "localhost", "app.localhost", "db.internal",
                     "www.example", "x.invalid", "nas.home.arpa"] {
            XCTAssertTrue(HostsHelperPolicy.isDevelopmentHostname(name), name)
        }
        for name in ["apple.com", "swscan.apple.com", "wpad", "myapp", "test", "internal", "home.arpa", ".test",
                     "printer.local", "example.com", "test.com", "mytest", "myapp.plant", "localhost.evil.com", ""] {
            XCTAssertFalse(HostsHelperPolicy.isDevelopmentHostname(name), name)
        }
    }

    /// 127.0.0.1 は名前を潰す用途にもなる。実在の名前は、ループバックでも LAN でも標準ユーザーには書かせない（F1）。
    func testStandardUsersCannotRedirectRealNames() {
        let entries = [
            HostsEntry(address: "127.0.0.1", hostname: "swscan.apple.com"),
            HostsEntry(address: "192.168.1.50", hostname: "intranet.corp.example.com"),
            HostsEntry(address: "127.0.0.1", hostname: "wpad"),
            HostsEntry(address: "::1", hostname: "apple.com"),
        ]
        XCTAssertEqual(HostsHelperPolicy.disallowedEntries(entries, callerIsAdministrator: false), entries)
        XCTAssertEqual(HostsHelperPolicy.violation(entries, callerIsAdministrator: false), .hostnameNotAllowed)
        XCTAssertNil(HostsHelperPolicy.violation(entries, callerIsAdministrator: true))
    }

    /// 外を指すアドレスがあれば、名前の理由より先にアドレスの理由を知らせる。
    func testViolationPrefersTheAddressReason() {
        let entries = [
            HostsEntry(address: "127.0.0.1", hostname: "apple.com"),
            HostsEntry(address: "203.0.113.5", hostname: "myapp.test"),
        ]
        XCTAssertEqual(HostsHelperPolicy.violation(entries, callerIsAdministrator: false), .addressNotAllowed)
        XCTAssertNil(HostsHelperPolicy.violation([HostsEntry(address: "127.0.0.1", hostname: "myapp.test")], callerIsAdministrator: false))
    }

    func testOnlyAdministratorsMayWritePublicAddresses() {
        let entries = [
            HostsEntry(address: "127.0.0.1", hostname: "myapp.test"),
            HostsEntry(address: "192.168.1.10", hostname: "nas.test"),
            HostsEntry(address: "203.0.113.5", hostname: "example.com"),
        ]
        XCTAssertEqual(HostsHelperPolicy.disallowedEntries(entries, callerIsAdministrator: true), [])
        XCTAssertEqual(HostsHelperPolicy.disallowedEntries(entries, callerIsAdministrator: false), [entries[2]])
        XCTAssertEqual(HostsHelperPolicy.disallowedEntries(Array(entries.prefix(2)), callerIsAdministrator: false), [])
    }

    func testAdministratorLookup() {
        XCTAssertTrue(HostsHelperPolicy.isAdministrator(uid: 0))
        // 存在しないユーザーは管理者ではない（制限が強い側に倒す）。
        XCTAssertFalse(HostsHelperPolicy.isAdministrator(uid: 987_654))
        // nobody は admin グループに入っていない。
        XCTAssertFalse(HostsHelperPolicy.isAdministrator(uid: uid_t(bitPattern: -2)))
    }

    /// 配布版は Developer ID の署名だけを相手にし、開発用の要件は Debug ビルドだけが使う。
    func testCodeSigningRequirementsAreValid() {
        let identifiers = [HostsHelperConstants.appBundleIdentifier, HostsHelperConstants.helperIdentifier]
        for identifier in identifiers {
            for text in [HostsHelperConstants.developerIDRequirement(identifier: identifier),
                         HostsHelperConstants.developmentRequirement(identifier: identifier)] {
                var requirement: SecRequirement?
                XCTAssertEqual(SecRequirementCreateWithString(text as CFString, [], &requirement), errSecSuccess, text)
                XCTAssertTrue(text.contains(#"identifier "\#(identifier)""#))
                XCTAssertTrue(text.contains(HostsHelperConstants.teamIdentifier))
            }
            let developerID = HostsHelperConstants.developerIDRequirement(identifier: identifier)
            XCTAssertTrue(developerID.contains("1.2.840.113635.100.6.2.6"))
            XCTAssertTrue(developerID.contains("1.2.840.113635.100.6.1.13"))
        }
        #if DEBUG
        XCTAssertEqual(HostsHelperConstants.clientRequirement,
                       HostsHelperConstants.developmentRequirement(identifier: HostsHelperConstants.appBundleIdentifier))
        #else
        XCTAssertEqual(HostsHelperConstants.clientRequirement,
                       HostsHelperConstants.developerIDRequirement(identifier: HostsHelperConstants.appBundleIdentifier))
        #endif
    }
}
