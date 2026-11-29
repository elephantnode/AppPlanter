import XCTest
@testable import AppPlanter

final class WorkingDirectoryCheckTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WorkingDirectoryCheckTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testExistingFolderIsAccepted() {
        XCTAssertNil(WorkingDirectoryCheck.problem(for: root.path))
        XCTAssertNil(WorkingDirectoryCheck.problem(for: "~"))
    }

    func testMissingFolderIsRejected() {
        XCTAssertEqual(WorkingDirectoryCheck.problem(for: root.appendingPathComponent("review-test").path), .missing)
    }

    func testPathThroughAFileIsMissing() throws {
        let file = root.appendingPathComponent("package.json")
        try Data().write(to: file)
        XCTAssertEqual(WorkingDirectoryCheck.problem(for: file.path), .notAFolder)
        XCTAssertEqual(WorkingDirectoryCheck.problem(for: file.appendingPathComponent("src").path), .missing)
    }

    func testRelativePathIsRejected() {
        XCTAssertEqual(WorkingDirectoryCheck.problem(for: "projects/site"), .notAbsolute)
    }

    func testEmptyPathIsLeftToTheRequiredCheck() {
        XCTAssertNil(WorkingDirectoryCheck.problem(for: ""))
    }

    /// 編集でフォルダを変えていなければ、外付けのディスクを外していても保存できる。
    func testUnchangedFolderOfAnExistingAppIsNotChecked() {
        let missing = root.appendingPathComponent("unmounted").path
        let app = DevApp(name: "site", workingDirectory: missing, shellCommand: "npm run dev")
        XCTAssertNil(WorkingDirectoryCheck.problem(for: missing, editing: app))
        XCTAssertEqual(WorkingDirectoryCheck.problem(for: missing + "-moved", editing: app), .missing)
        XCTAssertEqual(WorkingDirectoryCheck.problem(for: missing, editing: nil), .missing)
    }
}
