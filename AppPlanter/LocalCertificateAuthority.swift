import Foundation
import CryptoKit
import Security

/// CA の署名鍵。実体はキーチェーンにあり、鍵そのものは取り出さない。
nonisolated protocol CertificateSigningKey: Sendable {
    /// X9.63 非圧縮形式の公開鍵。
    var publicKey: Data { get }
    func sign(_ data: Data) throws -> Data
}

/// CA の署名鍵の置き場所。テストではメモリ上の実装に差し替え、実キーチェーンに触れない。
nonisolated protocol CertificateKeyStore: Sendable {
    func createKey(id: String) throws -> any CertificateSigningKey
    func key(id: String) throws -> (any CertificateSigningKey)?
    func removeKey(id: String) throws
}

/// CA 証明書を信頼する設定。テストでは差し替え、実際の信頼設定に触れない。
nonisolated protocol CertificateTrustStore: Sendable {
    func isTrusted(_ certificate: Data) -> Bool
    /// 信頼を登録する。macOS の確認が出るので、終わるまで戻らない。
    func trust(_ certificate: Data) throws
    func removeTrust(_ certificate: Data) throws
}

/// 今の CA の記録。`~/.appplanter/https/authority.json` に置く。秘密の情報は含まない。
nonisolated struct CertificateAuthorityRecord: Codable, Equatable, Sendable {
    let id: String
    let certificate: Data
    let commonName: String
    let permittedNames: [String]
    let expiresAt: Date
}

/// この Mac 専用のローカル CA。作成、信頼の登録、サーバー証明書の発行、削除。
///
/// 信頼の登録は利用者の確認を待って止まるので、メインスレッド以外から呼ぶこと。
nonisolated final class LocalCertificateAuthority: Sendable {

    enum Status: Equatable, Sendable {
        /// まだ無い、または記録と鍵が食い違っている。
        case missing
        /// 作ってあるが、信頼が外されている。
        case untrusted(CertificateAuthorityRecord)
        case ready(CertificateAuthorityRecord)
        /// 期限が近い。作り直しが要る。
        case expiring(CertificateAuthorityRecord)
    }

    enum AuthorityError: Error, Equatable, Sendable {
        /// 利用者が確認を取り消した。
        case cancelled
        case notReady
        /// 発行した証明書を macOS が受け付けない。
        case rejected
        case keychain(OSStatus)
        case file(String)
    }

    struct ServerIdentity: @unchecked Sendable {
        let identity: SecIdentity
        let certificate: Data
        let expiresAt: Date
    }

    static let authorityDays = 1825
    static let serverDays = 30
    private static let renewalMargin: TimeInterval = 30 * 86_400

    private let directory: URL
    private let keyStore: any CertificateKeyStore
    private let trustStore: any CertificateTrustStore
    private let now: @Sendable () -> Date

    init(
        directory: URL,
        keyStore: any CertificateKeyStore,
        trustStore: any CertificateTrustStore,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.directory = directory
        self.keyStore = keyStore
        self.trustStore = trustStore
        self.now = now
    }

    private var recordURL: URL { directory.appendingPathComponent("authority.json") }
    /// Node などに渡す CA 証明書（公開情報）。
    var pemURL: URL { directory.appendingPathComponent("ca.pem") }

    // MARK: - 状態

    func status() -> Status {
        guard let record = record(), (try? signingKey(for: record)) != nil else { return .missing }
        guard trustStore.isTrusted(record.certificate) else { return .untrusted(record) }
        return record.expiresAt.timeIntervalSince(now()) < Self.renewalMargin ? .expiring(record) : .ready(record)
    }

    /// 壊れた記録は「無い」として扱う。CA は作り直せる。
    private func record() -> CertificateAuthorityRecord? {
        guard let data = try? Data(contentsOf: recordURL) else { return nil }
        return try? JSONDecoder().decode(CertificateAuthorityRecord.self, from: data)
    }

    /// 記録ファイルは利用者のプロセスなら書き換えられる。鍵と証明書が対になっているときだけ使う。
    private func signingKey(for record: CertificateAuthorityRecord) throws -> any CertificateSigningKey {
        guard let key = try keyStore.key(id: record.id),
              let certificate = SecCertificateCreateWithData(nil, record.certificate as CFData),
              let publicKey = SecCertificateCopyKey(certificate),
              let external = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
              external == key.publicKey else { throw AuthorityError.notReady }
        return key
    }

    // MARK: - 作成と信頼

    /// `hostnames` に署名できる、信頼済みの CA を用意する。足りていれば何もしない。
    ///
    /// 作り直すときの範囲は、予約済み TLD と `hostnames` だけ。前の CA の範囲は引き継がない。
    ///
    /// 作り直すときは、新しい CA の信頼が済んでから古いものを消す。途中で取り消されても、
    /// 使えていたものは使えるまま残る。
    @discardableResult
    func prepare(hostnames: [String]) throws -> CertificateAuthorityRecord {
        let current = status()
        switch current {
        case .ready(let record) where CertificateScope.uncovered(hostnames, permittedNames: record.permittedNames).isEmpty:
            return record
        case .untrusted(let record)
            where CertificateScope.uncovered(hostnames, permittedNames: record.permittedNames).isEmpty
                && record.expiresAt.timeIntervalSince(now()) >= Self.renewalMargin:
            try trustStore.trust(record.certificate)
            return record
        default:
            break
        }

        let previous = record()
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        let key = try keyStore.createKey(id: id)
        do {
            let commonName = "AppPlanter Local CA (\(id))"
            // 前の CA の範囲は引き継がない。authority.json の permittedNames は証明書とは別の欄で、
            // 利用者のプロセスなら書き換えられる（鍵と証明書の照合では見抜けない）。範囲は、
            // 呼び出し側が確認の画面で見せた名前だけにする（`HTTPSStore.plannedScope`）。
            let permitted = CertificateScope.permittedNames(for: hostnames)
            let validity = X509Builder.Validity.days(Self.authorityDays, from: now())
            let certificate = try X509Builder.makeAuthority(
                commonName: commonName, publicKey: key.publicKey, permittedNames: permitted,
                validity: validity, sign: key.sign
            )
            try trustStore.trust(certificate)
            let record = CertificateAuthorityRecord(
                id: id, certificate: certificate, commonName: commonName,
                permittedNames: permitted, expiresAt: validity.notAfter
            )
            do {
                try write(record)
            } catch {
                try? trustStore.removeTrust(certificate)
                throw error
            }
            if let previous { discard(previous) }
            return record
        } catch {
            try? keyStore.removeKey(id: id)
            throw error
        }
    }

    /// 信頼、証明書、鍵、記録をすべて消す。
    func remove() throws {
        guard let record = record() else { return }
        try trustStore.removeTrust(record.certificate)
        try keyStore.removeKey(id: record.id)
        try? FileManager.default.removeItem(at: recordURL)
        try? FileManager.default.removeItem(at: pemURL)
    }

    private func discard(_ record: CertificateAuthorityRecord) {
        try? trustStore.removeTrust(record.certificate)
        try? keyStore.removeKey(id: record.id)
    }

    private func write(_ record: CertificateAuthorityRecord) throws {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try JSONEncoder().encode(record).write(to: recordURL, options: .atomic)
            try Data(X509Builder.pem(record.certificate).utf8).write(to: pemURL, options: .atomic)
        } catch {
            throw AuthorityError.file(error.localizedDescription)
        }
    }

    // MARK: - 発行

    /// サーバー証明書を発行する。鍵はこのプロセスのメモリの中だけで使う。
    func issue(hostnames: [String]) throws -> ServerIdentity {
        guard let record = record(), trustStore.isTrusted(record.certificate) else { throw AuthorityError.notReady }
        guard CertificateScope.uncovered(hostnames, permittedNames: record.permittedNames).isEmpty else {
            throw AuthorityError.notReady
        }
        let authorityKey = try signingKey(for: record)
        let serverKey = P256.Signing.PrivateKey()
        let validity = X509Builder.Validity.days(Self.serverDays, from: now())
        let der = try X509Builder.makeServerCertificate(
            hostnames: hostnames, publicKey: serverKey.publicKey.x963Representation,
            issuerCommonName: record.commonName, issuerPublicKey: authorityKey.publicKey,
            validity: validity, sign: authorityKey.sign
        )

        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
        ]
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData),
              let privateKey = SecKeyCreateWithData(serverKey.x963Representation as CFData, attributes as CFDictionary, nil),
              let identity = SecIdentityCreate(nil, certificate, privateKey),
              isAccepted(certificate, hostnames: hostnames, anchor: record.certificate) else {
            throw AuthorityError.rejected
        }
        return ServerIdentity(identity: identity, certificate: der, expiresAt: validity.notAfter)
    }

    /// 出す前に自分で検証する。記録の範囲と証明書の範囲が食い違っていても、ここで分かる。
    private func isAccepted(_ certificate: SecCertificate, hostnames: [String], anchor: Data) -> Bool {
        guard let anchor = SecCertificateCreateWithData(nil, anchor as CFData) else { return false }
        return hostnames.allSatisfy { hostname in
            var trust: SecTrust?
            SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, hostname as CFString), &trust)
            guard let trust else { return false }
            SecTrustSetAnchorCertificates(trust, [anchor] as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
            SecTrustSetNetworkFetchAllowed(trust, false)
            SecTrustSetVerifyDate(trust, now() as CFDate)
            return SecTrustEvaluateWithError(trust, nil)
        }
    }
}

// MARK: - キーチェーン

/// ログインキーチェーンに、書き出せない鍵として置く。
nonisolated struct KeychainCertificateKeyStore: CertificateKeyStore {

    private struct Key: CertificateSigningKey, @unchecked Sendable {
        let key: SecKey
        let publicKey: Data

        init(_ key: SecKey) throws {
            guard let publicKey = SecKeyCopyPublicKey(key),
                  let external = SecKeyCopyExternalRepresentation(publicKey, nil) as Data? else {
                throw LocalCertificateAuthority.AuthorityError.keychain(errSecInvalidKeyRef)
            }
            self.key = key
            self.publicKey = external
        }

        func sign(_ data: Data) throws -> Data {
            var error: Unmanaged<CFError>?
            guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, data as CFData, &error) else {
                throw LocalCertificateAuthority.AuthorityError.keychain(osStatus(of: error))
            }
            return signature as Data
        }
    }

    private func tag(_ id: String) -> Data { Data("com.elephantnode.AppPlanter.https-ca.\(id)".utf8) }

    func createKey(id: String) throws -> any CertificateSigningKey {
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrIsExtractable: false,
                kSecAttrApplicationTag: tag(id),
                kSecAttrLabel: "AppPlanter Local CA (\(id))",
            ] as [CFString: Any],
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            throw LocalCertificateAuthority.AuthorityError.keychain(osStatus(of: error))
        }
        return try Key(key)
    }

    func key(id: String) throws -> (any CertificateSigningKey)? {
        var query = self.query(id)
        query[kSecAttrKeyClass] = kSecAttrKeyClassPrivate
        query[kSecReturnRef] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item, CFGetTypeID(item) == SecKeyGetTypeID() else {
            throw LocalCertificateAuthority.AuthorityError.keychain(status)
        }
        return try Key(item as! SecKey)
    }

    func removeKey(id: String) throws {
        // 公開鍵も同じタグで保存されることがあるので、残らないよう繰り返す。
        var status = errSecSuccess
        var attempts = 0
        while status == errSecSuccess, attempts < 4 {
            status = SecItemDelete(query(id) as CFDictionary)
            attempts += 1
        }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LocalCertificateAuthority.AuthorityError.keychain(status)
        }
    }

    private func query(_ id: String) -> [CFString: Any] {
        [kSecClass: kSecClassKey, kSecAttrApplicationTag: tag(id)]
    }
}

/// ログインユーザーの信頼設定。用途は SSL に限る。
nonisolated struct UserCertificateTrustStore: CertificateTrustStore {

    func isTrusted(_ certificate: Data) -> Bool {
        guard let certificate = SecCertificateCreateWithData(nil, certificate as CFData) else { return false }
        var settings: CFArray?
        guard SecTrustSettingsCopyTrustSettings(certificate, .user, &settings) == errSecSuccess else { return false }
        // キーチェーンアクセスで「信頼しない」に変えられていれば、信頼済みとは扱わない。
        let denied = (settings as? [[String: Any]] ?? []).contains {
            ($0[kSecTrustSettingsResult as String] as? NSNumber)?.uint32Value == SecTrustSettingsResult.deny.rawValue
        }
        return !denied
    }

    func trust(_ certificate: Data) throws {
        guard let reference = SecCertificateCreateWithData(nil, certificate as CFData) else {
            throw LocalCertificateAuthority.AuthorityError.rejected
        }
        let added = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: reference] as CFDictionary, nil)
        guard added == errSecSuccess || added == errSecDuplicateItem else {
            throw LocalCertificateAuthority.AuthorityError.keychain(added)
        }
        let settings: [String: Any] = [
            kSecTrustSettingsPolicy as String: SecPolicyCreateSSL(true, nil),
            kSecTrustSettingsResult as String: NSNumber(value: SecTrustSettingsResult.trustRoot.rawValue),
        ]
        let status = SecTrustSettingsSetTrustSettings(reference, .user, settings as CFDictionary)
        guard status == errSecSuccess else {
            // 信頼しなかった証明書をキーチェーンに残さない。
            if added == errSecSuccess { deleteCertificate(reference) }
            throw error(status)
        }
    }

    func removeTrust(_ certificate: Data) throws {
        guard let reference = SecCertificateCreateWithData(nil, certificate as CFData) else { return }
        let status = SecTrustSettingsRemoveTrustSettings(reference, .user)
        guard status == errSecSuccess || status == errSecItemNotFound || status == errSecNoTrustSettings else {
            throw error(status)
        }
        deleteCertificate(reference)
    }

    private func deleteCertificate(_ certificate: SecCertificate) {
        SecItemDelete([kSecClass: kSecClassCertificate, kSecMatchItemList: [certificate]] as CFDictionary)
    }

    private func error(_ status: OSStatus) -> LocalCertificateAuthority.AuthorityError {
        switch status {
        case errSecUserCanceled, errAuthorizationCanceled, errAuthorizationDenied, errSecAuthFailed: return .cancelled
        default: return .keychain(status)
        }
    }
}

nonisolated private func osStatus(of error: Unmanaged<CFError>?) -> OSStatus {
    guard let error = error?.takeRetainedValue() else { return errSecInternalError }
    return OSStatus(truncatingIfNeeded: CFErrorGetCode(error))
}
