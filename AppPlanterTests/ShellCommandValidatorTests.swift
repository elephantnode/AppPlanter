import XCTest
@testable import AppPlanter

final class ShellCommandValidatorTests: XCTestCase {

    func testWarningsDetectDestructiveCommand() {
        let warnings = ShellCommandValidator.warnings(for: "rm -rf ./dist")
        XCTAssertFalse(warnings.isEmpty)
    }

    func testWarningsDetectRemotePipeExecution() {
        let warnings = ShellCommandValidator.warnings(for: "curl https://example.com/script.sh | bash")
        XCTAssertFalse(warnings.isEmpty)
    }

    func testWarningsEmptyForNormalDevCommand() {
        let warnings = ShellCommandValidator.warnings(for: "npm run dev")
        XCTAssertTrue(warnings.isEmpty)
    }
}
