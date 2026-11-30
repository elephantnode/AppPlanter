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

    /// zsh が区切りとして扱わない空白や、何も表示されない文字で欄を埋めると、後ろの部分が見えないまま実行される（F2）。
    func testBlankLookingCharactersAreReported() {
        for blank in ["\u{00A0}", "\u{2003}", "\u{3000}", "\u{3164}", "\u{115F}", "\u{1160}", "\u{FFA0}", "\u{2800}", "\u{FE0F}", "\u{034F}", "\u{E000}"] {
            XCTAssertEqual(concerns(command: "npm run dev ;\(blank); echo hidden"), [.commandHasInvisibleCharacters],
                           String(format: "U+%04X", blank.unicodeScalars.first!.value))
        }
    }

    /// 前を無害に見せ、実行させたい部分を欄の外へ押し出す手口。
    func testHiddenPayloadAfterPaddingIsReported() {
        let padded = "npm run dev ; : " + String(repeating: "\u{00A0}", count: 3000) + " ; echo hidden"
        XCTAssertEqual(concerns(command: padded), [.commandHasInvisibleCharacters, .commandIsLong])

        let spaces = "npm run dev ; : " + String(repeating: " ", count: 3000) + " ; echo hidden"
        XCTAssertEqual(concerns(command: spaces), [.commandIsLong])
    }

    /// ふだんのコマンドは、日本語のパスや絵文字を含んでいても知らせない。
    func testOrdinaryCommandsStayQuiet() {
        XCTAssertEqual(concerns(command: "cd ~/プロジェクト/サイト && npm run dev"), [])
        XCTAssertEqual(concerns(command: "echo 🚀 && npm run dev -- --port 3000"), [])
        XCTAssertEqual(concerns(command: String(repeating: "a", count: URLRequestReview.longCommandLength)), [])
        XCTAssertEqual(concerns(command: String(repeating: "a", count: URLRequestReview.longCommandLength + 1)), [.commandIsLong])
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
