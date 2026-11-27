import XCTest
@testable import AppPlanter

final class ProjectCommandDetectorTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("ProjectCommandDetectorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        try super.tearDownWithError()
    }

    private func touch(_ filename: String) throws {
        try Data().write(to: directory.appendingPathComponent(filename))
    }

    func testEmptyDirectoryHasNoSuggestion() {
        XCTAssertNil(ProjectCommandDetector.suggestedCommand(at: directory))
    }

    func testPackageJSONFallsBackToNPM() throws {
        try touch("package.json")
        XCTAssertEqual(ProjectCommandDetector.suggestedCommand(at: directory), "npm run dev")
    }

    func testPNPMLockWinsOverYarnLock() throws {
        try touch("package.json")
        try touch("yarn.lock")
        try touch("pnpm-lock.yaml")
        XCTAssertEqual(ProjectCommandDetector.suggestedCommand(at: directory), "pnpm dev")
    }

    func testYarnLock() throws {
        try touch("package.json")
        try touch("yarn.lock")
        XCTAssertEqual(ProjectCommandDetector.suggestedCommand(at: directory), "yarn dev")
    }

    /// package.json があれば他の候補より優先される。
    func testPackageJSONWinsOverMakefile() throws {
        try touch("package.json")
        try touch("Makefile")
        XCTAssertEqual(ProjectCommandDetector.suggestedCommand(at: directory), "npm run dev")
    }

    func testCargo() throws {
        try touch("Cargo.toml")
        XCTAssertEqual(ProjectCommandDetector.suggestedCommand(at: directory), "cargo run")
    }

    func testCompose() throws {
        try touch("compose.yml")
        XCTAssertEqual(ProjectCommandDetector.suggestedCommand(at: directory), "docker compose up")
    }

    func testMakefile() throws {
        try touch("Makefile")
        XCTAssertEqual(ProjectCommandDetector.suggestedCommand(at: directory), "make")
    }
}
