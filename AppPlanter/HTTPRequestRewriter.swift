import Foundation

/// 1 本の接続で届く HTTP/1.1 リクエストを順に読み、転送用のヘッダーを付ける。
///
/// 解釈するのはリクエスト側だけ。本文はそのまま流し、終わりを数えて次のリクエストの先頭を見つける。
/// 転送先と解釈が食い違う余地のあるもの（長さの指定が二重など）は、直さずに拒否する。
nonisolated struct HTTPRequestRewriter {

    enum Rejection: Int, Error, Equatable {
        case badRequest = 400
        /// 証明書で選んだ名前と違う Host。別のアプリの要求を、この接続の転送先へ流さない。
        case misdirected = 421
        case headTooLarge = 431
    }

    struct Output: Equatable {
        var forward = Data()
        var rejection: Rejection?
    }

    static let maxHeadBytes = 64 * 1024
    private static let maxLineBytes = 8 * 1024

    private enum State {
        case head
        case body(remaining: Int)
        case chunkSize
        case chunkData(remaining: Int)
        case trailers(consumed: Int)
        /// WebSocket への切り替えを求めた後、転送先の答えを待っている。届いたものは送らずに溜める。
        ///
        /// 101 を待たずに素通しにすると、転送先が切り替えを断ったとき、その後ろのバイト列が
        /// Host の確認も X-Forwarded-* の差し替えも経ずに、次のリクエストとして読まれる（SEC-07）。
        case awaitingUpgrade
        /// WebSocket に切り替わった後。以降は解釈しない。
        case tunnel
        case rejected
    }

    private let serverName: String
    private let port: UInt16
    private var state = State.head
    private var buffer = [UInt8]()

    init(serverName: String, port: UInt16) {
        self.serverName = HostnameValidator.normalizedHostname(serverName)
        self.port = port
    }

    /// 切り替えの答えを待っているか。待っている間は、転送先からの応答の先頭を
    /// `upgradeAnswer(_:)` で調べ、`upgradeAnswered(switched:)` で知らせる。
    var isAwaitingUpgrade: Bool {
        if case .awaitingUpgrade = state { return true }
        return false
    }

    mutating func consume(_ data: Data) -> Output {
        var output = Output()
        if case .rejected = state { return output }
        if case .tunnel = state { return Output(forward: data) }
        buffer += data
        if case .awaitingUpgrade = state {
            // クライアントは 101 を受け取るまで送らないはず。溜めすぎない。
            guard buffer.count <= Self.maxHeadBytes else {
                state = .rejected
                buffer = []
                return Output(rejection: .badRequest)
            }
            return output
        }

        do {
            while try step(&output) {}
        } catch {
            state = .rejected
            buffer = []
            output.rejection = error
        }
        return output
    }

    // MARK: - 状態遷移

    /// 1 段階進める。データが足りなければ false。
    private mutating func step(_ output: inout Output) throws(Rejection) -> Bool {
        switch state {
        case .head:
            // 前のリクエストの後ろに付く余分な空行は読み飛ばす（RFC 9112 2.2）。
            while buffer.starts(with: [0x0D, 0x0A]) { buffer.removeFirst(2) }
            guard let end = endOfHead() else {
                guard buffer.count <= Self.maxHeadBytes else { throw .headTooLarge }
                return false
            }
            guard end <= Self.maxHeadBytes else { throw .headTooLarge }
            let head = Array(buffer[..<end])
            buffer.removeFirst(end + 4)
            let (rewritten, next) = try rewriteHead(head)
            output.forward.append(rewritten)
            state = next
            // 切り替えを求めたら、答えが来るまで後ろは送らない。
            if case .awaitingUpgrade = next { return false }
            return true

        case .body(let remaining):
            return pass(remaining, &output) { $0 == 0 ? .head : .body(remaining: $0) }

        case .chunkSize:
            guard let line = try takeLine() else { return false }
            let digits = line.prefix { $0 != UInt8(ascii: ";") }
            guard let text = String(bytes: digits, encoding: .utf8)?.trimmingCharacters(in: .whitespaces),
                  !text.isEmpty, text.count <= 8, text.allSatisfy(\.isHexDigit),
                  let size = Int(text, radix: 16) else { throw .badRequest }
            // チャンク拡張は解釈が分かれやすいので落とし、サイズだけを書き直す。
            output.forward.append(Data((text + "\r\n").utf8))
            state = size == 0 ? .trailers(consumed: 0) : .chunkData(remaining: size + 2)
            return true

        case .chunkData(let remaining):
            // 末尾の CRLF を含めて数えている。
            if remaining <= 2 {
                guard buffer.count >= remaining else { return false }
                guard Array(buffer.prefix(remaining)) == Array([0x0D, 0x0A].suffix(remaining)) else { throw .badRequest }
                return pass(remaining, &output) { _ in .chunkSize }
            }
            return pass(remaining - 2, &output) { .chunkData(remaining: $0 + 2) }

        case .trailers(let consumed):
            guard let line = try takeLine() else { return false }
            guard consumed + line.count <= Self.maxHeadBytes else { throw .headTooLarge }
            // 末尾のヘッダーは転送しない。X-Forwarded-* などを後から差し込ませないため。
            if line.isEmpty {
                output.forward.append(contentsOf: [0x0D, 0x0A])
                state = .head
            } else {
                state = .trailers(consumed: consumed + line.count)
            }
            return true

        case .awaitingUpgrade, .tunnel, .rejected:
            return false
        }
    }

    // MARK: - 切り替えの答え

    enum UpgradeAnswer: Equatable {
        case needsMoreData
        case switched
        case notSwitched
    }

    /// 転送先の応答の先頭が `101 Switching Protocols` か。
    static func upgradeAnswer(_ prefix: Data) -> UpgradeAnswer {
        let expected = Array("HTTP/1.1 101".utf8)
        let bytes = Array(prefix.prefix(expected.count + 1))
        guard bytes.starts(with: expected.prefix(bytes.count)) else { return .notSwitched }
        guard bytes.count > expected.count else { return .needsMoreData }
        // 101 の後ろは理由句の前の空白か、行の終わり。1010 などは違う。
        return bytes[expected.count] == UInt8(ascii: " ") || bytes[expected.count] == 0x0D ? .switched : .notSwitched
    }

    /// 転送先の答えを受けて、溜めていたものを返す。
    ///
    /// 切り替わったら、溜めたものをそのまま送り、以降は解釈しない。断られたら、溜めたものを
    /// 次のリクエストとしてふつうに解釈する（Host の確認やヘッダーの差し替えを通す）。
    mutating func upgradeAnswered(switched: Bool) -> Output {
        guard case .awaitingUpgrade = state else { return Output() }
        if switched {
            state = .tunnel
            let output = Output(forward: Data(buffer))
            buffer = []
            return output
        }
        state = .head
        return consume(Data())
    }

    private mutating func pass(_ remaining: Int, _ output: inout Output, next: (Int) -> State) -> Bool {
        let count = min(remaining, buffer.count)
        guard count > 0 else { return false }
        output.forward.append(contentsOf: buffer[..<count])
        buffer.removeFirst(count)
        state = next(remaining - count)
        return true
    }

    private mutating func takeLine() throws(Rejection) -> [UInt8]? {
        guard let index = buffer.firstIndex(of: 0x0A) else {
            guard buffer.count <= Self.maxLineBytes else { throw .badRequest }
            return nil
        }
        guard index > 0, buffer[index - 1] == 0x0D, index <= Self.maxLineBytes else { throw .badRequest }
        let line = Array(buffer[..<(index - 1)])
        guard !line.contains(0x0D) else { throw .badRequest }
        buffer.removeFirst(index + 1)
        return line
    }

    /// 空行（CRLFCRLF）の手前の位置。
    private func endOfHead() -> Int? {
        guard buffer.count >= 4 else { return nil }
        var index = 0
        while index + 3 < buffer.count {
            if buffer[index] == 0x0D, buffer[index + 1] == 0x0A, buffer[index + 2] == 0x0D, buffer[index + 3] == 0x0A {
                return index
            }
            index += 1
        }
        return nil
    }

    // MARK: - ヘッダー

    /// 転送先に渡さないヘッダー。転送情報は AppPlanter だけが付ける。
    private static let strippedHeaders: Set<String> = [
        "forwarded", "x-forwarded-for", "x-forwarded-host", "x-forwarded-port",
        "x-forwarded-proto", "x-forwarded-ssl", "x-forwarded-server", "x-real-ip",
    ]

    private func rewriteHead(_ head: [UInt8]) throws(Rejection) -> (Data, State) {
        // ヘッダーは latin-1 として読む。バイト列を変えずに往復できる。
        guard let text = String(bytes: head, encoding: .isoLatin1) else { throw .badRequest }
        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst()
        guard !text.unicodeScalars.contains("\0"),
              ([requestLine] + lines).allSatisfy({ !$0.unicodeScalars.contains("\r") && !$0.unicodeScalars.contains("\n") })
        else { throw .badRequest }

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[2] == "HTTP/1.1" || parts[2] == "HTTP/1.0",
              Self.isToken(String(parts[0])),
              parts[0] != "CONNECT",
              parts[1].hasPrefix("/") || (parts[1] == "*" && parts[0] == "OPTIONS") else { throw .badRequest }

        var headers: [(name: String, value: String)] = []
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { throw .badRequest }
            let name = String(line[..<colon])
            // 名前の前後の空白や行の折り返しは、解釈が分かれるので受け付けない。
            guard Self.isToken(name) else { throw .badRequest }
            headers.append((name, line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))))
        }
        func values(_ name: String) -> [String] { headers.filter { $0.name.lowercased() == name }.map(\.value) }

        let hosts = values("host")
        guard hosts.count == 1 else { throw .badRequest }
        guard Self.hostname(in: hosts[0]) == serverName else { throw .misdirected }

        let lengths = values("content-length")
        let encodings = values("transfer-encoding")
        var next = State.head
        if !encodings.isEmpty {
            guard lengths.isEmpty, encodings.count == 1, encodings[0].lowercased() == "chunked",
                  parts[2] == "HTTP/1.1" else { throw .badRequest }
            next = .chunkSize
        } else if !lengths.isEmpty {
            guard lengths.count == 1, !lengths[0].isEmpty,
                  lengths[0].utf8.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
                  let length = Int(lengths[0]) else { throw .badRequest }
            next = length == 0 ? .head : .body(remaining: length)
        }

        let upgrades = values("upgrade").map { $0.lowercased() }
        let isWebSocket = upgrades == ["websocket"]
            && parts[0] == "GET"
            && values("connection").contains { $0.lowercased().contains("upgrade") }
        if isWebSocket {
            guard case .head = next else { throw .badRequest }
            next = .awaitingUpgrade
        }

        var result = requestLine + "\r\n"
        for header in headers {
            let name = header.name.lowercased()
            if Self.strippedHeaders.contains(name) { continue }
            // WebSocket 以外への切り替え（h2c など）は、以降を解釈できなくなるので持ち込ませない。
            if !isWebSocket, name == "upgrade" || name == "http2-settings" { continue }
            result += "\(header.name): \(header.value)\r\n"
        }
        result += "X-Forwarded-For: ::1\r\n"
        result += "X-Forwarded-Proto: https\r\n"
        result += "X-Forwarded-Host: \(hosts[0])\r\n"
        result += "X-Forwarded-Port: \(port)\r\n\r\n"
        guard let data = result.data(using: .isoLatin1) else { throw .badRequest }
        return (data, next)
    }

    /// `host[:port]` のホスト部分。
    private static func hostname(in host: String) -> String? {
        let parts = host.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count) else { return nil }
        if parts.count == 2, UInt16(parts[1]) == nil { return nil }
        return HostnameValidator.normalizedHostname(String(parts[0]))
    }

    private static func isToken(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || "!#$%&'*+-.^_`|~".unicodeScalars.contains(scalar))
        }
    }
}
