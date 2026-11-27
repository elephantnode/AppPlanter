import XCTest
import CryptoKit
import Security
@testable import AppPlanter

/// 作った証明書を macOS 自身の検証に通す。アンカーはその場で指定し、信頼設定やキーチェーンには触れない。
final class X509BuilderTests: XCTestCase {

    private struct Authority {
        let key = P256.Signing.PrivateKey()
        let permitted: [String]
        let der: Data

        init(permitted: [String], now: Date = Date()) throws {
            let key = self.key
            self.permitted = permitted
            der = try X509Builder.makeAuthority(
                commonName: "Test CA", publicKey: key.publicKey.x963Representation,
                permittedNames: permitted, validity: .days(1825, from: now),
                sign: { try key.signature(for: $0).derRepresentation }
            )
        }

        func issue(_ hostnames: [String], now: Date = Date(), signer: P256.Signing.PrivateKey? = nil) throws -> Data {
            let signingKey = signer ?? key
            return try X509Builder.makeServerCertificate(
                hostnames: hostnames, publicKey: P256.Signing.PrivateKey().publicKey.x963Representation,
                issuerCommonName: "Test CA", issuerPublicKey: key.publicKey.x963Representation,
                validity: .days(30, from: now), sign: { try signingKey.signature(for: $0).derRepresentation }
            )
        }
    }

    private func isTrusted(_ leaf: Data, hostname: String, authority: Data) throws -> Bool {
        let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, leaf as CFData))
        let anchor = try XCTUnwrap(SecCertificateCreateWithData(nil, authority as CFData))
        var trust: SecTrust?
        SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, hostname as CFString), &trust)
        let unwrapped = try XCTUnwrap(trust)
        SecTrustSetAnchorCertificates(unwrapped, [anchor] as CFArray)
        SecTrustSetAnchorCertificatesOnly(unwrapped, true)
        SecTrustSetNetworkFetchAllowed(unwrapped, false)
        return SecTrustEvaluateWithError(unwrapped, nil)
    }

    func testIssuedCertificateIsAcceptedForItsNames() throws {
        let authority = try Authority(permitted: ["test", "app.plant"])
        let leaf = try authority.issue(["myapp.test", "app.plant"])
        XCTAssertTrue(try isTrusted(leaf, hostname: "myapp.test", authority: authority.der))
        XCTAssertTrue(try isTrusted(leaf, hostname: "app.plant", authority: authority.der))
        XCTAssertFalse(try isTrusted(leaf, hostname: "other.test", authority: authority.der))
    }

    func testNamesOutsideScopeAreRejectedBySystem() throws {
        let authority = try Authority(permitted: ["test", "app.plant"])
        XCTAssertFalse(try isTrusted(authority.issue(["www.google.com"]), hostname: "www.google.com", authority: authority.der))
        XCTAssertFalse(try isTrusted(authority.issue(["evil.plant"]), hostname: "evil.plant", authority: authority.der))
        XCTAssertFalse(try isTrusted(authority.issue(["myapp.test", "www.google.com"]), hostname: "myapp.test", authority: authority.der))
    }

    /// DNS の制限だけでは IP アドレス宛ての証明書を止められない。除外の指定が効いていることを確かめる。
    func testIPAddressesAreRejectedBySystem() throws {
        for (address, text) in [(Data([127, 0, 0, 1]), "127.0.0.1"), (Data([8, 8, 8, 8]), "8.8.8.8"),
                                (Data(repeating: 0, count: 15) + Data([1]), "::1")] {
            XCTAssertFalse(try isTrustedWithIP(address, text: text, excludesIP: true), text)
        }
        // 対照: 除外しなければ通る（このテスト自体が空振りしていないことの確認）。
        XCTAssertTrue(try isTrustedWithIP(Data([127, 0, 0, 1]), text: "127.0.0.1", excludesIP: false))
    }

    private func isTrustedWithIP(_ address: Data, text: String, excludesIP: Bool) throws -> Bool {
        let key = P256.Signing.PrivateKey()
        let publicKey = key.publicKey.x963Representation
        let sign: X509Builder.Signer = { try key.signature(for: $0).derRepresentation }
        let authority = try X509Builder.makeAuthority(
            commonName: "Test CA", publicKey: publicKey, permittedNames: ["test"],
            validity: .days(100, from: Date()), sign: sign, excludesAllIPAddresses: excludesIP
        )
        let leaf = try X509Builder.makeServerCertificate(
            altNames: [DER.tagged(0x87, address)], publicKey: P256.Signing.PrivateKey().publicKey.x963Representation,
            issuerCommonName: "Test CA", issuerPublicKey: publicKey, validity: .days(30, from: Date()), sign: sign
        )
        return try isTrusted(leaf, hostname: text, authority: authority)
    }

    func testExpiredAndForgedCertificatesAreRejected() throws {
        let authority = try Authority(permitted: ["test"])
        let expired = try authority.issue(["myapp.test"], now: Date(timeIntervalSinceNow: -40 * 86_400))
        XCTAssertFalse(try isTrusted(expired, hostname: "myapp.test", authority: authority.der))
        let forged = try authority.issue(["myapp.test"], signer: P256.Signing.PrivateKey())
        XCTAssertFalse(try isTrusted(forged, hostname: "myapp.test", authority: authority.der))
    }

    func testRejectsInvalidInput() {
        XCTAssertThrowsError(try X509Builder.makeServerCertificate(
            hostnames: [], publicKey: Data(), issuerCommonName: "", issuerPublicKey: Data(),
            validity: .days(1, from: Date()), sign: { $0 }))
        XCTAssertThrowsError(try X509Builder.makeAuthority(
            commonName: "x", publicKey: Data([1, 2]), permittedNames: ["test"],
            validity: .days(1, from: Date()), sign: { $0 }))
    }

    func testDERPrimitives() {
        XCTAssertEqual(DER.oid([1, 2, 840, 10045, 4, 3, 2]), Data([0x06, 8, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 4, 3, 2]))
        XCTAssertEqual(DER.integer(Data([0, 0x80])), Data([2, 2, 0, 0x80]))
        XCTAssertEqual(DER.integer(Data()), Data([2, 1, 0]))
        XCTAssertEqual(DER.octetString(Data(repeating: 1, count: 300)).prefix(4), Data([4, 0x82, 1, 0x2C]))
        XCTAssertEqual(DER.time(Date(timeIntervalSince1970: 0)), Data([0x17, 13]) + Data("700101000000Z".utf8))
        XCTAssertEqual(DER.time(Date(timeIntervalSince1970: 2_524_608_000)), Data([0x18, 15]) + Data("20500101000000Z".utf8))
    }
}

final class CertificateScopeTests: XCTestCase {

    func testReservedTLDsCoverWholeTLDAndOthersOnlyTheName() {
        XCTAssertEqual(CertificateScope.permittedName(for: "My.App.Test"), "test")
        XCTAssertEqual(CertificateScope.permittedName(for: "wp-tether.plant"), "wp-tether.plant")
        XCTAssertEqual(CertificateScope.permittedName(for: "myapp.dev"), "myapp.dev")
    }

    func testScopeIsReservedTLDsAndTheGivenNames() {
        XCTAssertEqual(CertificateScope.permittedNames(for: ["a.dev", "x.myapp.test"]),
                       ["a.dev", "internal", "localhost", "test"])
        XCTAssertEqual(CertificateScope.describedScope(["a.dev", "internal", "localhost", "test"]), ["a.dev"])
    }

    /// ドットの無い名前は範囲に入れない。入れると TLD 全体（`*.com`、`*.myapp`）に署名できてしまう。
    func testSingleLabelNamesNeverEnterTheScope() {
        for name in ["com", "myapp", "dev", "test"] {
            XCTAssertEqual(CertificateScope.ineligibility(of: name), .singleLabel, name)
            XCTAssertNil(CertificateScope.permittedName(for: name), name)
        }
        XCTAssertEqual(CertificateScope.permittedNames(for: ["com", "myapp"]), ["internal", "localhost", "test"])
        XCTAssertEqual(CertificateScope.ineligibility(of: "http://x.test"), .invalid)
        XCTAssertNil(CertificateScope.ineligibility(of: "myapp.test"))
        XCTAssertNil(CertificateScope.ineligibility(of: "a.myapp.test"))
        XCTAssertNil(CertificateScope.ineligibility(of: "foo.example.com"))
        // HTTPS にできない名前は「範囲外」として数えない（確認の画面を出し続けないため）。
        XCTAssertEqual(CertificateScope.uncovered(["myapp", "b.dev"], permittedNames: ["test"]), ["b.dev"])
    }

    func testReservedTLDDetection() {
        XCTAssertTrue(CertificateScope.isReserved("a.myapp.test"))
        XCTAssertTrue(CertificateScope.isReserved("API.Localhost"))
        XCTAssertFalse(CertificateScope.isReserved("app.planter"))
        XCTAssertFalse(CertificateScope.isReserved("foo.example.com"))
    }

    func testCoverageFollowsLabelBoundaries() {
        XCTAssertTrue(CertificateScope.covers("a.b.test", permittedNames: ["test"]))
        XCTAssertTrue(CertificateScope.covers("sub.app.dev", permittedNames: ["app.dev"]))
        XCTAssertFalse(CertificateScope.covers("myapp.dev", permittedNames: ["app.dev"]))
        XCTAssertEqual(CertificateScope.uncovered(["a.test", "b.dev"], permittedNames: ["test"]), ["b.dev"])
    }
}
