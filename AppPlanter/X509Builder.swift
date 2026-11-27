import Foundation
import CryptoKit

/// X.509 証明書（DER）の組み立て。鍵は P-256、署名は ECDSA-SHA256 に固定する。
///
/// macOS には証明書を作る公開 API が無い。ここでするのは決まった形に並べることだけで、
/// 鍵の生成と署名の計算は呼び出し元（CryptoKit / Security.framework）が行う。
nonisolated enum X509Builder {

    /// P-256 の公開鍵（X9.63 非圧縮形式、65 バイト）。
    typealias PublicKey = Data
    /// 渡したデータへの ECDSA-SHA256 署名（DER 形式）を返す。
    typealias Signer = (Data) throws -> Data

    enum BuildError: Error, Equatable {
        case invalidPublicKey
        case noNames
    }

    struct Validity: Equatable {
        let notBefore: Date
        let notAfter: Date

        /// 時計のわずかなずれで「まだ有効でない」とならないよう、開始を 1 時間前にする。
        static func days(_ days: Int, from now: Date) -> Validity {
            Validity(notBefore: now.addingTimeInterval(-3600), notAfter: now.addingTimeInterval(TimeInterval(days) * 86_400))
        }
    }

    /// 自己署名の CA 証明書。`permittedNames` 以外の DNS 名と、すべての IP アドレスには署名できない。
    static func makeAuthority(
        commonName: String,
        publicKey: PublicKey,
        permittedNames: [String],
        validity: Validity,
        sign: Signer,
        excludesAllIPAddresses: Bool = true
    ) throws -> Data {
        guard !permittedNames.isEmpty else { throw BuildError.noNames }
        let name = distinguishedName(commonName)
        // IP アドレスは DNS の制限では縛れないので、IPv4 / IPv6 の全域を除外として書く。
        // 引数で外せるのは、除外が効いていることをテストで対照するためだけ。
        let excludedIPs = [Data(repeating: 0, count: 8), Data(repeating: 0, count: 32)]
        let permitted = DER.tagged(0xA0, permittedNames.map { DER.sequence([DER.tagged(0x82, Data($0.utf8))]) })
        let excluded = DER.tagged(0xA1, excludedIPs.map { DER.sequence([DER.tagged(0x87, $0)]) })
        let constraints = DER.sequence(excludesAllIPAddresses ? [permitted, excluded] : [permitted])
        return try certificate(
            issuer: name, subject: name, publicKey: publicKey, validity: validity,
            extensions: [
                ext([2, 5, 29, 19], critical: true, DER.sequence([DER.boolean(true), DER.integer(Data([0]))])),
                // keyCertSign | cRLSign
                ext([2, 5, 29, 15], critical: true, DER.bitString(Data([0x06]), unusedBits: 1)),
                ext([2, 5, 29, 14], critical: false, DER.octetString(keyIdentifier(publicKey))),
                ext([2, 5, 29, 30], critical: true, constraints),
            ],
            sign: sign
        )
    }

    /// サーバー証明書。
    static func makeServerCertificate(
        hostnames: [String],
        publicKey: PublicKey,
        issuerCommonName: String,
        issuerPublicKey: PublicKey,
        validity: Validity,
        sign: Signer
    ) throws -> Data {
        try makeServerCertificate(
            altNames: hostnames.map { DER.tagged(0x82, Data($0.utf8)) }, publicKey: publicKey,
            issuerCommonName: issuerCommonName, issuerPublicKey: issuerPublicKey, validity: validity, sign: sign
        )
    }

    /// - Parameter altNames: SAN に入れる GeneralName（DER）。
    static func makeServerCertificate(
        altNames: [Data],
        publicKey: PublicKey,
        issuerCommonName: String,
        issuerPublicKey: PublicKey,
        validity: Validity,
        sign: Signer
    ) throws -> Data {
        guard !altNames.isEmpty else { throw BuildError.noNames }
        return try certificate(
            issuer: distinguishedName(issuerCommonName),
            // ブラウザは SAN だけを見る。CN は 64 文字までなので、ホスト名は入れない。
            subject: distinguishedName("AppPlanter HTTPS"),
            publicKey: publicKey, validity: validity,
            extensions: [
                ext([2, 5, 29, 19], critical: true, DER.sequence([])),
                ext([2, 5, 29, 15], critical: true, DER.bitString(Data([0x80]), unusedBits: 7)),
                ext([2, 5, 29, 37], critical: false, DER.sequence([DER.oid([1, 3, 6, 1, 5, 5, 7, 3, 1])])),
                ext([2, 5, 29, 17], critical: false, DER.sequence(altNames)),
                ext([2, 5, 29, 14], critical: false, DER.octetString(keyIdentifier(publicKey))),
                ext([2, 5, 29, 35], critical: false, DER.sequence([DER.tagged(0x80, keyIdentifier(issuerPublicKey))])),
            ],
            sign: sign
        )
    }

    static func pem(_ der: Data) -> String {
        let body = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n"
    }

    // MARK: - 内部

    private static let ecdsaWithSHA256 = DER.sequence([DER.oid([1, 2, 840, 10045, 4, 3, 2])])

    private static func certificate(
        issuer: Data, subject: Data, publicKey: PublicKey, validity: Validity,
        extensions: [Data], sign: Signer
    ) throws -> Data {
        guard publicKey.count == 65, publicKey.first == 0x04 else { throw BuildError.invalidPublicKey }
        let keyInfo = DER.sequence([
            DER.sequence([DER.oid([1, 2, 840, 10045, 2, 1]), DER.oid([1, 2, 840, 10045, 3, 1, 7])]),
            DER.bitString(publicKey),
        ])
        let body = DER.sequence([
            DER.tagged(0xA0, [DER.integer(Data([2]))]),
            DER.integer(serialNumber()),
            ecdsaWithSHA256,
            issuer,
            DER.sequence([DER.time(validity.notBefore), DER.time(validity.notAfter)]),
            subject,
            keyInfo,
            DER.tagged(0xA3, [DER.sequence(extensions)]),
        ])
        return DER.sequence([body, ecdsaWithSHA256, DER.bitString(try sign(body))])
    }

    private static func serialNumber() -> Data {
        var generator = SystemRandomNumberGenerator()
        var bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        bytes[0] = (bytes[0] & 0x7F) | 0x40
        return Data(bytes)
    }

    private static func keyIdentifier(_ publicKey: PublicKey) -> Data {
        Data(SHA256.hash(data: publicKey).prefix(20))
    }

    private static func distinguishedName(_ commonName: String) -> Data {
        DER.sequence([DER.set([DER.sequence([DER.oid([2, 5, 4, 3]), DER.utf8String(commonName)])])])
    }

    private static func ext(_ oid: [UInt], critical: Bool, _ value: Data) -> Data {
        DER.sequence([DER.oid(oid)] + (critical ? [DER.boolean(true)] : []) + [DER.octetString(value)])
    }
}

/// DER の最小限の書き出し。
nonisolated enum DER {

    static func tagged(_ tag: UInt8, _ content: Data) -> Data {
        Data([tag]) + length(content.count) + content
    }

    static func tagged(_ tag: UInt8, _ items: [Data]) -> Data {
        tagged(tag, items.reduce(into: Data()) { $0.append($1) })
    }

    static func sequence(_ items: [Data]) -> Data { tagged(0x30, items) }
    static func set(_ items: [Data]) -> Data { tagged(0x31, items) }
    static func boolean(_ value: Bool) -> Data { tagged(0x01, Data([value ? 0xFF : 0x00])) }
    static func octetString(_ value: Data) -> Data { tagged(0x04, value) }
    static func utf8String(_ value: String) -> Data { tagged(0x0C, Data(value.utf8)) }

    static func bitString(_ value: Data, unusedBits: UInt8 = 0) -> Data {
        tagged(0x03, Data([unusedBits]) + value)
    }

    /// 符号なしの大きな整数。負数と解釈されないよう、必要なら 0 を前に補う。
    static func integer(_ magnitude: Data) -> Data {
        var bytes = Array(magnitude.drop { $0 == 0 })
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return tagged(0x02, Data(bytes))
    }

    static func oid(_ parts: [UInt]) -> Data {
        var bytes = [UInt8(parts[0] * 40 + parts[1])]
        for part in parts.dropFirst(2) {
            var chunk = [UInt8(part & 0x7F)]
            var rest = part >> 7
            while rest > 0 {
                chunk.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
                rest >>= 7
            }
            bytes += chunk
        }
        return tagged(0x06, Data(bytes))
    }

    /// 2049 年までは UTCTime、以降は GeneralizedTime（RFC 5280）。
    static func time(_ date: Date) -> Data {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = parts.year ?? 1970
        let two = { (value: Int?) in (value ?? 0) < 10 ? "0\(value ?? 0)" : "\(value ?? 0)" }
        let rest = [parts.month, parts.day, parts.hour, parts.minute, parts.second].map(two).joined() + "Z"
        return year < 2050
            ? tagged(0x17, Data((two(year % 100) + rest).utf8))
            : tagged(0x18, Data(("\(year)" + rest).utf8))
    }

    private static func length(_ count: Int) -> Data {
        if count < 0x80 { return Data([UInt8(count)]) }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}
