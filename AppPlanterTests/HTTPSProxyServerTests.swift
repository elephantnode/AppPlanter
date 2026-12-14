import XCTest
import Network
@testable import AppPlanter

/// 一時ポートで動かす。443 番、実キーチェーン、信頼設定には触れない。
final class HTTPSProxyServerTests: XCTestCase {

    private var directory: URL!
    private var authority: LocalCertificateAuthority!
    private var server: HTTPSProxyServer!
    private var backends: [Backend] = []
    private var port: UInt16 = 0
    private let queue = DispatchQueue(label: "HTTPSProxyServerTests")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AppPlanterProxy-\(UUID().uuidString)")
        authority = LocalCertificateAuthority(directory: directory, keyStore: MemoryKeyStore(), trustStore: MemoryTrustStore())
        _ = try authority.prepare(hostnames: ["a.test"])
    }

    override func tearDown() {
        server?.stop()
        backends.forEach { $0.stop() }
        backends = []
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: - HTTP

    func testForwardsWithHeadersAndReturnsResponse() throws {
        let backend = try makeBackend { _ in Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".utf8) }
        try startServer(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)])
        let response = try request("GET /x HTTP/1.1\r\nHost: a.test\r\n\r\n", until: "ok")
        XCTAssertTrue(response.hasPrefix("HTTP/1.1 200 OK"))
        XCTAssertTrue(backend.received.contains("GET /x HTTP/1.1\r\nHost: a.test\r\n"))
        XCTAssertTrue(backend.received.contains("X-Forwarded-Proto: https\r\n"))
    }

    /// 開発サーバーが IPv4 でしか受けないときも、::1 の次に試してつながる。
    func testFallsBackToIPv4Upstream() throws {
        let backend = try makeBackend { _ in Data("HTTP/1.1 204 No Content\r\n\r\n".utf8) }
        try startServer(routes: ["a.test": .upstream(hosts: ["::1", "127.0.0.1"], port: backend.port)])
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: a.test\r\n\r\n", until: "\r\n\r\n").hasPrefix("HTTP/1.1 204"))
    }

    func testLargeBodyRoundTrips() throws {
        let body = String(repeating: "0123456789", count: 200_000)
        let backend = try makeBackend { text in
            text.hasSuffix("END") ? Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count + 3)\r\n\r\n\(body)END".utf8) : nil
        }
        try startServer(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)])
        let response = try request("POST / HTTP/1.1\r\nHost: a.test\r\nContent-Length: \(body.utf8.count + 3)\r\n\r\n\(body)END", until: "END")
        XCTAssertTrue(response.hasSuffix(body + "END"))
        XCTAssertTrue(backend.received.hasSuffix(body + "END"))
    }

    func testStoppedAppShowsPage() throws {
        let backend = try makeBackend { _ in nil }
        let closedPort = backend.port
        backend.stop()
        try startServer(routes: ["a.test": .upstream(hosts: ["::1", "127.0.0.1"], port: closedPort)])
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: a.test\r\n\r\n", until: "</html>").hasPrefix("HTTP/1.1 502"))
    }

    func testMismatchedHostIsRefused() throws {
        let backend = try makeBackend { _ in Data("HTTP/1.1 200 OK\r\n\r\n".utf8) }
        try startServer(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)])
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: b.test\r\n\r\n", until: "</html>").hasPrefix("HTTP/1.1 421"))
        XCTAssertEqual(backend.received, "")
    }

    func testRoutesCanChangeWhileRunning() throws {
        let backend = try makeBackend { _ in Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".utf8) }
        try startServer(routes: ["a.test": .unavailable(.noURL)])
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: a.test\r\n\r\n", until: "</html>").hasPrefix("HTTP/1.1 502"))
        server.update(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)])
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: a.test\r\n\r\n", until: "ok").hasPrefix("HTTP/1.1 200"))
        // 証明書を差し替えても待ち受けは続く。
        server.start(port: port, identity: try authority.issue(hostnames: ["a.test", "b.test"]).identity,
                     routes: ["b.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)])
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: b.test\r\n\r\n", serverName: "b.test", until: "ok").hasPrefix("HTTP/1.1 200"))
    }

    // MARK: - WebSocket

    func testWebSocketBytesPassBothWays() throws {
        let backend = try makeBackend { text in
            if text.hasSuffix("PING") { return Data("PONG".utf8) }
            return text.hasSuffix("\r\n\r\n") ? Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n".utf8) : nil
        }
        try startServer(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)])
        let client = try connectTLS("a.test")
        send(client, "GET /ws HTTP/1.1\r\nHost: a.test\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
        XCTAssertTrue(try read(client, until: "\r\n\r\n").hasPrefix("HTTP/1.1 101"))
        send(client, "PING")
        XCTAssertEqual(try read(client, until: "PONG"), "PONG")
        client.cancel()
    }

    /// 切り替えを断られた後のバイト列は、素通しにせず次のリクエストとして確かめる（SEC-07）。
    func testRefusedUpgradeDoesNotTunnel() throws {
        let backend = try makeBackend { text in
            text.hasSuffix("\r\n\r\n") && !text.contains("/admin") ? Data("HTTP/1.1 400 Bad Request\r\nContent-Length: 2\r\n\r\nno".utf8) : nil
        }
        try startServer(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)])
        let client = try connectTLS("a.test")
        defer { client.cancel() }
        send(client, "GET /ws HTTP/1.1\r\nHost: a.test\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n"
             + "GET /admin HTTP/1.1\r\nHost: b.test\r\n\r\n")
        XCTAssertTrue(try read(client, until: "no").hasPrefix("HTTP/1.1 400"))
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(backend.received.contains("/admin"), backend.received)
    }

    // MARK: - 上限

    /// 上限を超えた接続はすぐに閉じる。上限内の接続はそのまま使える（SEC-08）。
    func testConnectionsBeyondTheLimitAreClosed() throws {
        let backend = try makeBackend { _ in Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".utf8) }
        try startServer(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)], maxLinks: 2)
        let held = (0..<2).map { _ -> NWConnection in
            let connection = NWConnection(host: "::1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            connection.start(queue: queue)
            return connection
        }
        defer { held.forEach { $0.cancel() } }
        Thread.sleep(forTimeInterval: 0.3)
        let extra = NWConnection(host: "::1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        defer { extra.cancel() }
        extra.start(queue: queue)
        XCTAssertTrue(closes(extra))

        held.forEach { $0.cancel() }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: a.test\r\n\r\n", until: "ok").hasPrefix("HTTP/1.1 200"))
    }

    /// TLS を確立した後、リクエストを送らない接続は切る。
    func testSilentConnectionIsClosedAfterTheTimeout() throws {
        try startServer(routes: ["a.test": .unavailable(.noURL)], requestHeadTimeout: 1)
        let client = try connectTLS("a.test")
        defer { client.cancel() }
        XCTAssertTrue(closes(client, within: 5))
    }

    // MARK: - 素通し

    /// 担当でない名前と、TLS でないデータは、1 バイトも変えずに IPv4 側へ渡す。
    func testOtherNamesPassThroughUnchanged() throws {
        let hello = TLSClientHelloParserTests.records(TLSClientHelloParserTests.handshake(serverName: "wp.example"))
        for payload in [hello, Data("GET / HTTP/1.1\r\n\r\n".utf8)] {
            let other = try makeBackend { _ in Data("OTHER".utf8) }
            try startServer(routes: ["a.test": .unavailable(.noURL)], passthrough: other.port)
            let client = NWConnection(host: "::1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            client.start(queue: queue)
            client.send(content: payload, completion: .contentProcessed { _ in })
            XCTAssertEqual(try read(client, until: "OTHER"), "OTHER")
            XCTAssertEqual(other.receivedData, payload)
            client.cancel()
            server.stop()
        }
    }

    func testPassThroughTargetMissingJustCloses() throws {
        let gone = try makeBackend { _ in nil }
        gone.stop()
        try startServer(routes: [:], passthrough: gone.port)
        let client = NWConnection(host: "::1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        client.start(queue: queue)
        client.send(content: Data("GET / HTTP/1.1\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        XCTAssertEqual(try? read(client, until: "never"), nil)
    }

    // MARK: - 待ち受け

    func testDoesNotListenOnIPv4() throws {
        try startServer(routes: [:])
        XCTAssertFalse(canConnect("127.0.0.1", port))
        XCTAssertTrue(canConnect("::1", port))
        server.stop()
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(canConnect("::1", port))
    }

    /// Docker の Caddy のように、IPv4 の全アドレスで同じポートが使われていても起動でき、IPv4 側には影響しない。
    func testCoexistsWithIPv4WildcardListener() throws {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, length) == 0 ? getsockname(descriptor, $0, &length) : -1
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(listen(descriptor, 8), 0)
        let backend = try makeBackend { _ in Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".utf8) }
        try startServer(routes: ["a.test": .upstream(hosts: ["127.0.0.1"], port: backend.port)],
                        listenPort: UInt16(bigEndian: address.sin_port))
        XCTAssertTrue(try request("GET / HTTP/1.1\r\nHost: a.test\r\n\r\n", until: "ok").hasPrefix("HTTP/1.1 200"))

        // 素通しの宛先を差し替えなければ、IPv4 側の同じポートに届く。
        let client = NWConnection(host: "::1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        client.start(queue: queue)
        client.send(content: Data("other".utf8), completion: .contentProcessed { _ in })
        let accepted = accept(descriptor, nil, nil)
        XCTAssertGreaterThanOrEqual(accepted, 0)
        var buffer = [UInt8](repeating: 0, count: 16)
        let count = recv(accepted, &buffer, buffer.count, 0)
        XCTAssertEqual(String(decoding: buffer.prefix(max(count, 0)), as: UTF8.self), "other")
        close(accepted)
        client.cancel()
    }

    /// 素通しでも大きなデータが欠けず、片側を閉じた後も反対側は届く。
    func testPassThroughLargeDataAndHalfClose() throws {
        let body = Data(repeating: 0x41, count: 3_000_000)
        let other = try makeBackend { text in text.hasSuffix("END") ? body + Data("DONE".utf8) : nil }
        try startServer(routes: [:], passthrough: other.port)
        let client = NWConnection(host: "::1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        client.start(queue: queue)
        client.send(content: body + Data("END".utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        XCTAssertEqual(try read(client, until: "DONE").utf8.count, body.count + 4)
        XCTAssertEqual(other.receivedData, body + Data("END".utf8))
        client.cancel()
    }

    func testReportsPortInUseAndRecovers() throws {
        try startServer(routes: [:])
        let failed = expectation(description: "in use")
        let second = HTTPSProxyServer { if $0 == .portInUse { failed.fulfill() } }
        second.start(port: port, identity: try authority.issue(hostnames: ["a.test"]).identity, routes: [:])
        wait(for: [failed], timeout: 5)
        second.stop()
        XCTAssertTrue(canConnect("::1", port))
    }

    func testLoopbackPeerCheck() {
        func check(_ host: NWEndpoint.Host) -> Bool { HTTPSProxyServer.isLoopback(.hostPort(host: host, port: 1)) }
        XCTAssertTrue(check("::1"))
        XCTAssertTrue(check("127.0.0.1"))
        XCTAssertFalse(check("192.168.1.2"))
        XCTAssertFalse(check("fe80::1"))
        XCTAssertFalse(check("example.com"))
        var peer = sockaddr_in6()
        XCTAssertFalse(LoopbackListener.isLoopback(peer))
        peer.sin6_addr = in6addr_loopback
        XCTAssertTrue(LoopbackListener.isLoopback(peer))
    }

    // MARK: - 補助

    private func startServer(routes: [String: HTTPSRoute], passthrough: UInt16? = nil, listenPort: UInt16? = nil,
                             maxLinks: Int = HTTPSProxyServer.defaultMaxLinks,
                             requestHeadTimeout: TimeInterval = HTTPSProxyServer.defaultRequestHeadTimeout) throws {
        port = try listenPort ?? Self.freePort()
        let running = expectation(description: "running")
        running.assertForOverFulfill = false
        server = HTTPSProxyServer(passthroughPort: passthrough, maxLinks: maxLinks,
                                  requestHeadTimeout: requestHeadTimeout) { if $0 == .running { running.fulfill() } }
        server.start(port: port, identity: try authority.issue(hostnames: ["a.test"]).identity, routes: routes)
        wait(for: [running], timeout: 5)
    }

    private func connectTLS(_ serverName: String) throws -> NWConnection {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, serverName)
        let pem = try String(contentsOf: authority.pemURL, encoding: .utf8)
        let der = try XCTUnwrap(Data(base64Encoded: pem.split(separator: "\n").filter { !$0.hasPrefix("-") }.joined()))
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let trust = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, serverName as CFString))
            SecTrustSetAnchorCertificates(trust, [SecCertificateCreateWithData(nil, der as CFData)!] as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, true)
            complete(SecTrustEvaluateWithError(trust, nil))
        }, queue)
        let connection = NWConnection(host: "::1", port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls))
        let ready = expectation(description: "tls")
        connection.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        connection.start(queue: queue)
        wait(for: [ready], timeout: 5)
        return connection
    }

    private func request(_ text: String, serverName: String = "a.test", until marker: String) throws -> String {
        let client = try connectTLS(serverName)
        defer { client.cancel() }
        send(client, text)
        return try read(client, until: marker)
    }

    private func send(_ connection: NWConnection, _ text: String) {
        connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
    }

    private func read(_ connection: NWConnection, until marker: String) throws -> String {
        let box = Box()
        let done = expectation(description: "read")
        func next() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, isComplete, error in
                box.data += data ?? Data()
                if box.data.suffix(marker.utf8.count) == Data(marker.utf8) { box.matched = true }
                if box.matched || isComplete || error != nil { done.fulfill() } else { next() }
            }
        }
        next()
        wait(for: [done], timeout: 10)
        guard box.matched else { throw CocoaError(.fileReadUnknown) }
        return String(decoding: box.data, as: UTF8.self)
    }

    /// 相手が接続を閉じるか。何も送らずに、終わりかエラーが届くのを待つ。
    private func closes(_ connection: NWConnection, within timeout: TimeInterval = 3) -> Bool {
        let box = Box()
        let done = expectation(description: "closed")
        done.assertForOverFulfill = false
        func next() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isComplete, error in
                if isComplete || error != nil { box.matched = true; done.fulfill() } else if data != nil { next() }
            }
        }
        next()
        wait(for: [done], timeout: timeout)
        return box.matched
    }

    private func canConnect(_ host: NWEndpoint.Host, _ port: UInt16) -> Bool {
        let box = Box()
        let done = expectation(description: "connect")
        done.assertForOverFulfill = false
        let connection = NWConnection(host: host, port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: box.matched = true; done.fulfill()
            case .waiting, .failed: done.fulfill()
            default: break
            }
        }
        connection.start(queue: queue)
        wait(for: [done], timeout: 5)
        connection.cancel()
        return box.matched
    }

    private func makeBackend(_ reply: @escaping @Sendable (String) -> Data?) throws -> Backend {
        let backend = try Backend(reply: reply)
        backends.append(backend)
        return backend
    }

    /// 空いているポートを OS に選ばせる。
    private static func freePort() throws -> UInt16 {
        let descriptor = socket(AF_INET6, SOCK_STREAM, 0)
        defer { close(descriptor) }
        var address = sockaddr_in6()
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let result = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(descriptor, $0, length) == 0 ? getsockname(descriptor, $0, &length) : -1
            }
        }
        guard result == 0 else { throw CocoaError(.fileReadUnknown) }
        return UInt16(bigEndian: address.sin6_port)
    }

    private nonisolated final class Box: @unchecked Sendable {
        var data = Data()
        var matched = false
    }

    /// 受け取ったものを覚え、`reply` が返したものを送る 127.0.0.1 のサーバー。
    private nonisolated final class Backend: @unchecked Sendable {
        private let listener: NWListener
        private let queue = DispatchQueue(label: "Backend")
        private var connections: [NWConnection] = []
        private var data = Data()
        private let reply: @Sendable (String) -> Data?

        var port: UInt16 { listener.port!.rawValue }
        var receivedData: Data { queue.sync { data } }
        var received: String { String(decoding: receivedData, as: UTF8.self) }

        init(reply: @escaping @Sendable (String) -> Data?) throws {
            self.reply = reply
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: parameters)
            let ready = DispatchSemaphore(value: 0)
            listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                self.connections.append(connection)
                connection.start(queue: self.queue)
                self.receive(connection)
            }
            listener.start(queue: queue)
            guard ready.wait(timeout: .now() + 5) == .success else { throw CocoaError(.fileReadUnknown) }
        }

        private func receive(_ connection: NWConnection) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] chunk, _, isComplete, error in
                guard let self else { return }
                self.data += chunk ?? Data()
                if chunk != nil, let answer = self.reply(String(decoding: self.data, as: UTF8.self)) {
                    connection.send(content: answer, completion: .contentProcessed { _ in })
                }
                if !isComplete, error == nil { self.receive(connection) }
            }
        }

        func stop() {
            listener.cancel()
            queue.sync { connections.forEach { $0.cancel() } }
        }
    }
}
