import XCTest
@testable import AppPlanter

final class AppOrderingTests: XCTestCase {
    private let ids = (0..<4).map { _ in UUID() }

    private func moved(_ from: Int, _ edge: AppOrdering.Edge, _ to: Int) -> [Int]? {
        guard let move = AppOrdering.move(ids[from], to: edge, of: ids[to], within: ids) else { return nil }
        let apps = ids.map { DevApp(id: $0, name: "", workingDirectory: "", shellCommand: "") }
        return AppOrdering.moving(apps, from: move.source, to: move.destination, within: ids).map { ids.firstIndex(of: $0.id)! }
    }

    func testMoves() {
        XCTAssertEqual(moved(0, .after, 2), [1, 2, 0, 3])
        XCTAssertEqual(moved(0, .before, 2), [1, 0, 2, 3])
        XCTAssertEqual(moved(3, .before, 0), [3, 0, 1, 2])
        XCTAssertEqual(moved(0, .after, 3), [1, 2, 3, 0])
        XCTAssertEqual(moved(3, .after, 1), [0, 1, 3, 2])
    }

    func testMovesThatChangeNothing() {
        XCTAssertNil(moved(1, .before, 1))
        XCTAssertNil(moved(1, .after, 1))
        XCTAssertNil(moved(0, .before, 1))
        XCTAssertNil(moved(2, .after, 1))
        XCTAssertNil(AppOrdering.move(UUID(), to: .before, of: ids[0], within: ids))
        XCTAssertNil(AppOrdering.move(ids[0], to: .before, of: UUID(), within: ids))
    }

    func testDropPosition() {
        let rows = [AppOrdering.RowFrame(id: ids[0], minY: 0, maxY: 100), .init(id: ids[1], minY: 100, maxY: 200)]
        func at(_ y: CGFloat) -> String? {
            AppOrdering.dropPosition(atY: y, rows: rows).map { "\(ids.firstIndex(of: $0.id)!)\($0.edge)" }
        }
        XCTAssertEqual(at(20), "0before")
        XCTAssertEqual(at(80), "0after")
        XCTAssertEqual(at(130), "1before")
        XCTAssertEqual(at(180), "1after")
        XCTAssertEqual(at(-50), "0before")
        XCTAssertEqual(at(900), "1after")
        XCTAssertNil(AppOrdering.dropPosition(atY: 10, rows: []))
    }
}
