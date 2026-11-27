import XCTest
@testable import AppPlanter

final class LocalURLDetectorTests: XCTestCase {

    func testDetectsLocalhostURL() {
        let text = "ready on http://localhost:5173/"
        XCTAssertEqual(LocalURLDetector.firstURL(in: text), "http://localhost:5173/")
    }

    func testNormalizesZeroAddressToLocalhost() {
        let text = "Listening on http://0.0.0.0:8080"
        XCTAssertEqual(LocalURLDetector.firstURL(in: text), "http://localhost:8080")
    }

    func testReturnsNilWhenNoURLExists() {
        XCTAssertNil(LocalURLDetector.firstURL(in: "server started"))
    }
}
