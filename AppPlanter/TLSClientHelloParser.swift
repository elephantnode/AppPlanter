import Foundation

/// TLS の最初のメッセージ（ClientHello）から、接続先の名前（SNI）を読む。復号はしない。
///
/// 自分の名前の接続だけを受け、それ以外は中身に触れず本来の宛先へ渡すために使う。
nonisolated enum TLSClientHelloParser {

    enum Result: Equatable {
        /// まだ足りない。続きを受け取ってから、先頭から読み直す。
        case needsMoreData
        case serverName(String)
        /// TLS だが名前の指定が無い。
        case noServerName
        /// TLS の ClientHello ではない、または壊れている。
        case notTLS
    }

    /// これを超えても読み終わらない相手は、TLS とみなさない。
    static let maxBytes = 64 * 1024

    static func parse(_ data: Data) -> Result {
        let bytes = [UInt8](data)
        var handshake: [UInt8] = []
        var offset = 0

        // ClientHello は複数のレコードに分かれることがあるので、つなげてから読む。
        while true {
            // 先頭が TLS でなければ、続きを待たずに判断する。
            if offset < bytes.count, bytes[offset] != 0x16 { return .notTLS }
            if offset + 1 < bytes.count, bytes[offset + 1] != 0x03 { return .notTLS }
            guard offset + 5 <= bytes.count else { return needMore(bytes) }
            let length = Int(bytes[offset + 3]) << 8 | Int(bytes[offset + 4])
            guard length > 0, length <= 16_640 else { return .notTLS }
            let end = min(offset + 5 + length, bytes.count)
            handshake += bytes[(offset + 5)..<end]

            if let type = handshake.first, type != 0x01 { return .notTLS }
            if handshake.count >= 4 {
                let total = Int(handshake[1]) << 16 | Int(handshake[2]) << 8 | Int(handshake[3])
                guard total <= maxBytes else { return .notTLS }
                if handshake.count >= 4 + total { return serverName(in: Array(handshake[4..<(4 + total)])) }
            }
            guard offset + 5 + length <= bytes.count else { return needMore(bytes) }
            offset += 5 + length
        }
    }

    private static func needMore(_ bytes: [UInt8]) -> Result {
        bytes.count >= maxBytes ? .notTLS : .needsMoreData
    }

    private static func serverName(in body: [UInt8]) -> Result {
        var reader = Reader(bytes: body)
        guard reader.skip(2 + 32),                       // version, random
              reader.vector(lengthBytes: 1) != nil,      // session id
              reader.vector(lengthBytes: 2) != nil,      // cipher suites
              reader.vector(lengthBytes: 1) != nil else { return .notTLS }
        guard !reader.isAtEnd else { return .noServerName }
        guard let extensions = reader.vector(lengthBytes: 2) else { return .notTLS }

        var list = Reader(bytes: extensions)
        while !list.isAtEnd {
            guard let type = list.integer(bytes: 2), let content = list.vector(lengthBytes: 2) else { return .notTLS }
            guard type == 0 else { continue }

            var extensionReader = Reader(bytes: content)
            guard let rawNames = extensionReader.vector(lengthBytes: 2) else { return .notTLS }
            var names = Reader(bytes: rawNames)
            while !names.isAtEnd {
                guard let kind = names.integer(bytes: 1), let name = names.vector(lengthBytes: 2) else { return .notTLS }
                if kind == 0 {
                    guard let text = String(bytes: name, encoding: .utf8), !text.isEmpty else { return .notTLS }
                    return .serverName(HostnameValidator.normalizedHostname(text))
                }
            }
        }
        return .noServerName
    }

    private struct Reader {
        let bytes: [UInt8]
        var offset = 0

        var isAtEnd: Bool { offset >= bytes.count }

        mutating func skip(_ count: Int) -> Bool {
            guard offset + count <= bytes.count else { return false }
            offset += count
            return true
        }

        mutating func integer(bytes count: Int) -> Int? {
            guard offset + count <= bytes.count else { return nil }
            defer { offset += count }
            return bytes[offset..<(offset + count)].reduce(0) { $0 << 8 | Int($1) }
        }

        mutating func vector(lengthBytes: Int) -> [UInt8]? {
            guard let length = integer(bytes: lengthBytes), offset + length <= bytes.count else { return nil }
            defer { offset += length }
            return Array(bytes[offset..<(offset + length)])
        }
    }
}
