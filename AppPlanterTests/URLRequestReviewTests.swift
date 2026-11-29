import XCTest
@testable import AppPlanter

@MainActor
final class URLRequestReviewTests: XCTestCase {

    private func concerns(directory: String = "/Users/x/site",
                          command: String = "npm run dev", existing: [DevApp] = []) -> [URLRequestReview.Concern] {
        URLRequestReview.concerns(workingDirectory: directory, shellCommand: command, existingApps: existing)
    }

    func testOrdinaryRequestHasNoConcerns() {
        XCTAssertEqual(concerns(), [])
        XCTAssertEqual(concerns(command: ""), [])
    }

    /// 1 行の欄では 2 行目以降が見えない。前後の改行は実行に影響しないので数えない。
    func testLineBreaksInsideTheCommandAreReported() {
        XCTAssertEqual(concerns(command: "npm run dev\necho hi"), [.commandHasLineBreaks])
        XCTAssertEqual(concerns(command: "npm run dev\r\n"), [])
        XCTAssertEqual(concerns(command: "a\u{2028}b"), [.commandHasLineBreaks])
    }

    /// 文字の向きを変える文字・幅の無い文字・制御文字は、見えている内容と実行される内容をずらせる。
    func testInvisibleCharactersAreReported() {
        XCTAssertEqual(concerns(command: "echo \u{202E}ved nur mpn"), [.commandHasInvisibleCharacters])
        XCTAssertEqual(concerns(command: "npm\u{200B} run dev"), [.commandHasInvisibleCharacters])
        XCTAssertEqual(concerns(command: "npm run dev\u{1B}[2K"), [.commandHasInvisibleCharacters])
        XCTAssertEqual(concerns(command: "npm\trun dev"), [])
    }

    func testDangerousCommandUsesTheValidatorsReasons() {
        let command = "sudo rm -rf /"
        let reasons = ShellCommandValidator.warnings(for: command).map(\.reason)
        XCTAssertFalse(reasons.isEmpty)
        XCTAssertEqual(concerns(command: command), reasons.map { .dangerousCommand($0) })
    }

    /// 同じフォルダの既存アプリを、名前で示す。同じ名前は `AppNameConflict` がシートで止める。
    func testSameFolderAsAnExistingAppIsReported() {
        let existing = DevApp(name: "My Site", workingDirectory: "/Users/x/site", shellCommand: "npm start")
        XCTAssertEqual(concerns(directory: "/Users/x/site/", existing: [existing]), [.sameDirectory("My Site")])
        XCTAssertEqual(concerns(directory: "/Users/x/other/../site", existing: [existing]), [.sameDirectory("My Site")])
        XCTAssertEqual(concerns(directory: "/Users/x/other", existing: [existing]), [])
    }
}
