import XCTest
@testable import AppPlanter

final class LocalURLRewriterTests: XCTestCase {

    func testRewritesLoopbackHostKeepingPortAndPath() {
        XCTAssertEqual(LocalURLRewriter.rewrite("http://localhost:3000/admin?x=1", toHost: "myapp.test"), "http://myapp.test:3000/admin?x=1")
        XCTAssertEqual(LocalURLRewriter.rewrite("https://127.0.0.1:8443", toHost: "MyApp.Test"), "https://myapp.test:8443")
        XCTAssertEqual(LocalURLRewriter.rewrite("http://[::1]:5173/", toHost: "myapp.test"), "http://myapp.test:5173/")
        XCTAssertEqual(LocalURLRewriter.rewrite(" http://0.0.0.0:8000 ", toHost: "myapp.test"), "http://myapp.test:8000")
    }

    /// すでに独自ドメインを書いた URL や、http/https 以外は触らない。
    func testLeavesOtherURLsAlone() {
        XCTAssertNil(LocalURLRewriter.rewrite("http://wp.test:8080", toHost: "myapp.test"))
        XCTAssertNil(LocalURLRewriter.rewrite("ftp://localhost:21", toHost: "myapp.test"))
        XCTAssertNil(LocalURLRewriter.rewrite("not a url", toHost: "myapp.test"))
    }

    func testRejectsInvalidHostname() {
        XCTAssertNil(LocalURLRewriter.rewrite("http://localhost:3000", toHost: "my app"))
        XCTAssertNil(LocalURLRewriter.rewrite("http://localhost:3000", toHost: "localhost"))
    }
}
