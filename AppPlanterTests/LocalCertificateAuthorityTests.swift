import XCTest
import CryptoKit
@testable import AppPlanter

/// メモリ上の鍵置き場。実キーチェーンには触れない。
nonisolated final class MemoryKeyStore: CertificateKeyStore, @unchecked Sendable {
    nonisolated struct Key: CertificateSigningKey {
        let key = P256.Signing.PrivateKey()
        var publicKey: Data { key.publicKey.x963Representation }
        func sign(_ data: Data) throws -> Data { try key.signature(for: data).derRepresentation }
    }
    private(set) var keys: [String: Key] = [:]

    func createKey(id: String) throws -> any CertificateSigningKey {
        let key = Key()
        keys[id] = key
        return key
    }
    func key(id: String) throws -> (any CertificateSigningKey)? { keys[id] }
    func removeKey(id: String) throws { keys[id] = nil }
    func replaceAll() { keys = keys.mapValues { _ in Key() } }
}

/// 実際の信頼設定には触れない。
nonisolated final class MemoryTrustStore: CertificateTrustStore, @unchecked Sendable {
    private(set) var trusted: Set<Data> = []
    private(set) var promptCount = 0
    var cancels = false

    func isTrusted(_ certificate: Data) -> Bool { trusted.contains(certificate) }
    func trust(_ certificate: Data) throws {
        promptCount += 1
        if cancels { throw LocalCertificateAuthority.AuthorityError.cancelled }
        trusted.insert(certificate)
    }
    func removeTrust(_ certificate: Data) throws { trusted.remove(certificate) }
    func revokeAll() { trusted = [] }
}

final class LocalCertificateAuthorityTests: XCTestCase {
    private var directory: URL!
    private var keys: MemoryKeyStore!
    private var trust: MemoryTrustStore!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AppPlanterCA-\(UUID().uuidString)")
        keys = MemoryKeyStore()
        trust = MemoryTrustStore()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func authority(now: Date = Date()) -> LocalCertificateAuthority {
        LocalCertificateAuthority(directory: directory, keyStore: keys, trustStore: trust, now: { now })
    }

    func testPrepareThenIssue() throws {
        let authority = authority()
        XCTAssertEqual(authority.status(), .missing)
        let record = try authority.prepare(hostnames: ["myapp.test"])
        XCTAssertEqual(authority.status(), .ready(record))
        XCTAssertNoThrow(try authority.issue(hostnames: ["myapp.test", "other.test"]))
        XCTAssertTrue(try String(contentsOf: authority.pemURL, encoding: .utf8).hasPrefix("-----BEGIN CERTIFICATE-----"))
        // 起動し直しても同じ CA を使い、確認は出さない。
        XCTAssertEqual(try self.authority().prepare(hostnames: ["b.test"]), record)
        XCTAssertEqual(trust.promptCount, 1)
    }

    func testCancelLeavesNothingBehind() {
        trust.cancels = true
        XCTAssertThrowsError(try authority().prepare(hostnames: ["a.test"])) {
            XCTAssertEqual($0 as? LocalCertificateAuthority.AuthorityError, .cancelled)
        }
        XCTAssertTrue(keys.keys.isEmpty)
        XCTAssertEqual(authority().status(), .missing)
    }

    func testOutOfScopeNameRecreatesAuthority() throws {
        let first = try authority().prepare(hostnames: ["a.test"])
        XCTAssertThrowsError(try authority().issue(hostnames: ["app.plant"]))
        let second = try authority().prepare(hostnames: ["app.plant"])
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNoThrow(try authority().issue(hostnames: ["app.plant", "a.test"]))
        // 古い CA は残さない。
        XCTAssertEqual(trust.trusted, [second.certificate])
        XCTAssertEqual(Array(keys.keys.keys), [second.id])
    }

    func testCancelledRecreationKeepsWorkingAuthority() throws {
        let first = try authority().prepare(hostnames: ["a.test"])
        trust.cancels = true
        XCTAssertThrowsError(try authority().prepare(hostnames: ["app.plant"]))
        XCTAssertEqual(authority().status(), .ready(first))
        XCTAssertNoThrow(try authority().issue(hostnames: ["a.test"]))
    }

    /// 信頼が外れた CA は信頼し直さず、作り直す。古い鍵は残さない。
    func testRevokedTrustIsDetectedAndReplaced() throws {
        let record = try authority().prepare(hostnames: ["a.test"])
        trust.revokeAll()
        XCTAssertEqual(authority().status(), .untrusted(record))
        XCTAssertThrowsError(try authority().issue(hostnames: ["a.test"]))
        let replaced = try authority().prepare(hostnames: ["a.test"])
        XCTAssertNotEqual(replaced.id, record.id)
        XCTAssertEqual(authority().status(), .ready(replaced))
        XCTAssertEqual(trust.trusted, [replaced.certificate])
        XCTAssertEqual(Array(keys.keys.keys), [replaced.id])
        XCTAssertNoThrow(try authority().issue(hostnames: ["a.test"]))
    }

    /// 同じ利用者のプロセスが、自分の鍵と名前の制限の広い CA を記録ファイルに置いても、
    /// それを信頼しない（F3）。信頼するのは、いま作った確認の画面どおりの CA だけ。
    func testPlantedAuthorityIsNeverTrusted() throws {
        let key = try keys.createKey(id: "evil")
        let validity = X509Builder.Validity.days(3650, from: Date())
        let planted = try X509Builder.makeAuthority(
            commonName: "Planted CA", publicKey: key.publicKey, permittedNames: ["com", "test"],
            validity: validity, sign: key.sign
        )
        let record = CertificateAuthorityRecord(
            id: "evil", certificate: planted, commonName: "Planted CA",
            permittedNames: ["com", "test"], expiresAt: validity.notAfter
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(record).write(to: directory.appendingPathComponent("authority.json"))
        XCTAssertEqual(authority().status(), .untrusted(record))

        let prepared = try authority().prepare(hostnames: ["a.test"])
        XCTAssertNotEqual(prepared.id, "evil")
        XCTAssertFalse(trust.isTrusted(planted))
        XCTAssertEqual(trust.trusted, [prepared.certificate])
        XCTAssertEqual(prepared.permittedNames, CertificateScope.permittedNames(for: ["a.test"]))
        XCTAssertNil(try keys.key(id: "evil"))
        XCTAssertThrowsError(try authority().issue(hostnames: ["www.example.com"]))
    }

    /// 記録ファイルの証明書とキーチェーンの鍵が対になっていなければ使わない。
    func testMismatchedKeyIsNotUsed() throws {
        _ = try authority().prepare(hostnames: ["a.test"])
        keys.replaceAll()
        XCTAssertEqual(authority().status(), .missing)
        XCTAssertThrowsError(try authority().issue(hostnames: ["a.test"]))
    }

    func testTamperedScopeIsRejectedBeforeUse() throws {
        _ = try authority().prepare(hostnames: ["a.test"])
        let url = directory.appendingPathComponent("authority.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["permittedNames"] = ["com"]
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        XCTAssertThrowsError(try authority().issue(hostnames: ["www.google.com"])) {
            XCTAssertEqual($0 as? LocalCertificateAuthority.AuthorityError, .rejected)
        }
    }

    /// 作り直すときに、書き換えられた記録の範囲（`com` など）を新しい CA に持ち込まない。
    /// 前の CA の範囲は、記録が正しくても引き継がない。
    func testRecreationDoesNotCarryOverTheRecordedScope() throws {
        _ = try authority().prepare(hostnames: ["old.plant"])
        let url = directory.appendingPathComponent("authority.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["permittedNames"] = ["com", "old.plant", "test"]
        try JSONSerialization.data(withJSONObject: json).write(to: url)

        let second = try authority().prepare(hostnames: ["new.plant"])
        XCTAssertEqual(second.permittedNames, ["internal", "localhost", "new.plant", "test"])
        XCTAssertThrowsError(try authority().issue(hostnames: ["old.plant"]))
    }

    func testExpiringAuthorityIsRecreated() throws {
        let first = try authority(now: Date(timeIntervalSinceNow: -1800 * 86_400)).prepare(hostnames: ["a.test"])
        XCTAssertEqual(authority().status(), .expiring(first))
        XCTAssertNotEqual(try authority().prepare(hostnames: ["a.test"]).id, first.id)
    }

    func testRemoveDeletesEverything() throws {
        let authority = authority()
        _ = try authority.prepare(hostnames: ["a.test"])
        try authority.remove()
        XCTAssertTrue(trust.trusted.isEmpty)
        XCTAssertTrue(keys.keys.isEmpty)
        XCTAssertEqual(authority.status(), .missing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: authority.pemURL.path))
    }
}
