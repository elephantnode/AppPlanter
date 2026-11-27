import XCTest
@testable import AppPlanter

final class DevAppDragTests: XCTestCase {

    func testRoundTripsAnAppID() {
        let id = UUID()
        XCTAssertEqual(DevAppDrag.decodeAppID(DevAppDrag.encode(id)), id)
    }

    /// 不正なドロップを黙って受け入れないこと。
    func testRejectsPayloadsThatAreNotAnAppID() {
        XCTAssertNil(DevAppDrag.decodeAppID(Data()))
        XCTAssertNil(DevAppDrag.decodeAppID(Data("not a uuid".utf8)))
        XCTAssertNil(DevAppDrag.decodeAppID(Data([0xFF, 0xFE])))
    }

    func testToleratesSurroundingWhitespace() {
        let id = UUID()
        XCTAssertEqual(DevAppDrag.decodeAppID(Data("  \(id.uuidString)\n".utf8)), id)
    }

    func testItemProviderAdvertisesTheDeclaredType() {
        let app = DevApp(name: "web", workingDirectory: "/tmp/web", shellCommand: "npm run dev")
        let provider = DevAppDrag.itemProvider(for: app)

        XCTAssertTrue(provider.registeredTypeIdentifiers.contains(DevAppDrag.typeIdentifier))
    }
}
