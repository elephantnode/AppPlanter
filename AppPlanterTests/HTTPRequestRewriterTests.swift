import XCTest
@testable import AppPlanter

final class HTTPRequestRewriterTests: XCTestCase {

    private func rewriter() -> HTTPRequestRewriter { HTTPRequestRewriter(serverName: "myapp.test", port: 443) }

    private let added = "X-Forwarded-For: ::1\r\nX-Forwarded-Proto: https\r\nX-Forwarded-Host: myapp.test\r\nX-Forwarded-Port: 443\r\n\r\n"

    private func run(_ text: String, chunk: Int? = nil) -> (String, HTTPRequestRewriter.Rejection?) {
        var target = rewriter()
        let data = Data(text.utf8)
        var forwarded = Data()
        var rejection: HTTPRequestRewriter.Rejection?
        let size = chunk ?? max(data.count, 1)
        var offset = 0
        while offset < data.count {
            let output = target.consume(Data(data[offset..<min(offset + size, data.count)]))
            forwarded += output.forward
            rejection = rejection ?? output.rejection
            offset += size
        }
        return (String(decoding: forwarded, as: UTF8.self), rejection)
    }

    private func rejection(_ text: String) -> HTTPRequestRewriter.Rejection? { run(text).1 }

    func testAddsForwardedHeadersAndKeepsHost() {
        let (text, error) = run("GET /a?b=1 HTTP/1.1\r\nHost: myapp.test\r\nCookie: x=1\r\n\r\n")
        XCTAssertNil(error)
        XCTAssertEqual(text, "GET /a?b=1 HTTP/1.1\r\nHost: myapp.test\r\nCookie: x=1\r\n" + added)
    }

    func testSpoofedForwardedHeadersAreDropped() {
        let (text, _) = run("GET / HTTP/1.1\r\nHost: myapp.test\r\nx-forwarded-proto: http\r\nForwarded: for=1.2.3.4\r\nX-Real-IP: 1.2.3.4\r\n\r\n")
        XCTAssertEqual(text, "GET / HTTP/1.1\r\nHost: myapp.test\r\n" + added)
    }

    /// 1 本の接続に続けて届くリクエストを、どんな区切りで受け取っても同じ結果にする。
    func testKeepAliveWithBodiesAtEverySplit() {
        let input = "POST /1 HTTP/1.1\r\nHost: myapp.test\r\nContent-Length: 5\r\n\r\nhello"
            + "POST /2 HTTP/1.1\r\nHost: myapp.test\r\nTransfer-Encoding: chunked\r\n\r\n3;ext=1\r\nabc\r\nA\r\n0123456789\r\n0\r\nX-Forwarded-Proto: http\r\n\r\n"
            + "GET /3 HTTP/1.1\r\nHost: myapp.test\r\n\r\n"
        let expected = "POST /1 HTTP/1.1\r\nHost: myapp.test\r\nContent-Length: 5\r\n" + added + "hello"
            + "POST /2 HTTP/1.1\r\nHost: myapp.test\r\nTransfer-Encoding: chunked\r\n" + added + "3\r\nabc\r\nA\r\n0123456789\r\n0\r\n\r\n"
            + "GET /3 HTTP/1.1\r\nHost: myapp.test\r\n" + added
        for size in 1...input.utf8.count {
            let (text, error) = run(input, chunk: size)
            XCTAssertNil(error)
            XCTAssertEqual(text, expected, "chunk \(size)")
        }
    }

    func testBodyThatLooksLikeARequestIsNotRewritten() {
        let body = "GET / HTTP/1.1\r\nHost: evil.test\r\n\r\n"
        let (text, error) = run("POST / HTTP/1.1\r\nHost: myapp.test\r\nContent-Length: \(body.utf8.count)\r\n\r\n" + body)
        XCTAssertNil(error)
        XCTAssertTrue(text.hasSuffix(added + body))
    }

    func testWebSocketSwitchesToTunnel() {
        let head = "GET /ws HTTP/1.1\r\nHost: myapp.test\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\n"
        var target = rewriter()
        XCTAssertEqual(String(decoding: target.consume(Data((head + "\r\n").utf8)).forward, as: UTF8.self), head + added)
        XCTAssertTrue(target.isAwaitingUpgrade)
        // 101 が来るまでは送らずに溜め、来たらそのまま流す。
        let early = Data([0x81, 0x80, 9, 9, 9, 9])
        XCTAssertEqual(target.consume(early), .init())
        XCTAssertEqual(target.upgradeAnswered(switched: true), .init(forward: early))
        let frame = Data([0x81, 0x85, 1, 2, 3, 4, 0, 0, 0, 0, 0])
        XCTAssertEqual(target.consume(frame), .init(forward: frame))
    }

    /// 切り替えが断られたら、後ろのバイト列は素通しにせず、次のリクエストとして確かめる（SEC-07）。
    func testRefusedUpgradeKeepsCheckingRequests() {
        let upgrade = "GET /ws HTTP/1.1\r\nHost: myapp.test\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n"
        var target = rewriter()
        _ = target.consume(Data(upgrade.utf8))
        XCTAssertEqual(target.consume(Data("GET /admin HTTP/1.1\r\nHost: other.test\r\nX-Forwarded-For: 10.0.0.1\r\n\r\n".utf8)), .init())
        XCTAssertEqual(target.upgradeAnswered(switched: false).rejection, .misdirected)

        var allowed = rewriter()
        _ = allowed.consume(Data(upgrade.utf8))
        _ = allowed.consume(Data("GET /next HTTP/1.1\r\nHost: myapp.test\r\nX-Forwarded-For: 10.0.0.1\r\n\r\n".utf8))
        let text = String(decoding: allowed.upgradeAnswered(switched: false).forward, as: UTF8.self)
        XCTAssertEqual(text, "GET /next HTTP/1.1\r\nHost: myapp.test\r\n" + added)
        XCTAssertFalse(allowed.isAwaitingUpgrade)
    }

    func testDataHeldWhileAwaitingUpgradeIsLimited() {
        var target = rewriter()
        _ = target.consume(Data("GET /ws HTTP/1.1\r\nHost: myapp.test\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n".utf8))
        XCTAssertEqual(target.consume(Data(count: HTTPRequestRewriter.maxHeadBytes + 1)).rejection, .badRequest)
    }

    func testUpgradeAnswer() {
        func answer(_ text: String) -> HTTPRequestRewriter.UpgradeAnswer { HTTPRequestRewriter.upgradeAnswer(Data(text.utf8)) }
        XCTAssertEqual(answer("HTTP/1.1 101 Switching Protocols\r\n"), .switched)
        XCTAssertEqual(answer("HTTP/1.1 101\r\n"), .switched)
        XCTAssertEqual(answer("HTTP/1.1 10"), .needsMoreData)
        XCTAssertEqual(answer("HTTP/1.1 101"), .needsMoreData)
        XCTAssertEqual(answer("HTTP/1.1 400 Bad Request\r\n"), .notSwitched)
        XCTAssertEqual(answer("HTTP/1.1 1010"), .notSwitched)
        XCTAssertEqual(answer("garbage"), .notSwitched)
    }

    func testOtherUpgradesAreStripped() {
        let (text, _) = run("GET / HTTP/1.1\r\nHost: myapp.test\r\nUpgrade: h2c\r\nHTTP2-Settings: x\r\n\r\n")
        XCTAssertEqual(text, "GET / HTTP/1.1\r\nHost: myapp.test\r\n" + added)
    }

    func testHostMustMatchCertificateName() {
        XCTAssertNil(rejection("GET / HTTP/1.1\r\nHost: MyApp.test:443\r\n\r\n"))
        XCTAssertEqual(rejection("GET / HTTP/1.1\r\nHost: other.test\r\n\r\n"), .misdirected)
        // 2 つ目のリクエストでも確かめる。
        let (text, error) = run("GET / HTTP/1.1\r\nHost: myapp.test\r\n\r\nGET / HTTP/1.1\r\nHost: other.test\r\n\r\n")
        XCTAssertEqual(error, .misdirected)
        XCTAssertFalse(text.contains("other.test"))
    }

    func testAmbiguousRequestsAreRejected() {
        let base = "POST / HTTP/1.1\r\nHost: myapp.test\r\n"
        let bad = [
            base + "Content-Length: 5\r\nTransfer-Encoding: chunked\r\n\r\n",
            base + "Content-Length: 5\r\nContent-Length: 5\r\n\r\n",
            base + "Content-Length: +5\r\n\r\n",
            base + "Content-Length: 5, 5\r\n\r\n",
            base + "Content-Length: 99999999999999999999\r\n\r\n",
            base + "Transfer-Encoding: gzip, chunked\r\n\r\n",
            base + "Transfer-Encoding : chunked\r\n\r\n",
            base + "X: a\r\n folded\r\n\r\n",
            base + "X: a\nY: b\r\n\r\n",
            base + "X: a\rY: b\r\n\r\n",
            base + "Host: other.test\r\n\r\n",
            base + "Transfer-Encoding: chunked\r\n\r\nzz\r\n",
            base + "Transfer-Encoding: chunked\r\n\r\n3\r\nabcXX",
            base + "Transfer-Encoding: chunked\r\n\r\n-1\r\n",
            "POST / HTTP/1.0\r\nHost: myapp.test\r\nTransfer-Encoding: chunked\r\n\r\n",
            "GET / HTTP/1.1\r\n\r\n",
            "GET http://myapp.test/ HTTP/1.1\r\nHost: myapp.test\r\n\r\n",
            "CONNECT myapp.test:443 HTTP/1.1\r\nHost: myapp.test\r\n\r\n",
            "GET  / HTTP/1.1\r\nHost: myapp.test\r\n\r\n",
            "GET / HTTP/2.0\r\nHost: myapp.test\r\n\r\n",
        ]
        for text in bad {
            XCTAssertEqual(rejection(text), .badRequest, text)
        }
    }

    func testNothingIsForwardedAfterRejection() {
        var target = rewriter()
        XCTAssertNotNil(target.consume(Data("BAD\r\n\r\n".utf8)).rejection)
        XCTAssertEqual(target.consume(Data("GET / HTTP/1.1\r\nHost: myapp.test\r\n\r\n".utf8)), .init())
    }

    func testOversizedHeadIsRejected() {
        XCTAssertEqual(rejection("GET / HTTP/1.1\r\nHost: myapp.test\r\nX: " + String(repeating: "a", count: 70_000)), .headTooLarge)
    }

    func testNonASCIIHeaderBytesSurvive() {
        let (text, error) = run("GET / HTTP/1.1\r\nHost: myapp.test\r\nX-Name: 日本語\r\n\r\n")
        XCTAssertNil(error)
        XCTAssertTrue(text.contains("X-Name: 日本語\r\n"))
    }
}
