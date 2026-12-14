import XCTest
@testable import AppPlanter

/// エージェントが名乗る名前で、確認の画面を偽れないこと（脅威モデル T20）。
final class AgentClientNameTests: XCTestCase {
    private func name(_ raw: String?) -> String {
        AgentClientName.sanitized(raw, fallback: "appplanter-agent")
    }

    func testOrdinaryNamesAreKept() {
        XCTAssertEqual(name("claude-code"), "claude-code")
        XCTAssertEqual(name("  Claude Code  "), "Claude Code")
        XCTAssertEqual(name("エージェント"), "エージェント")
    }

    /// 改行で見出しに偽の説明文を足せない。
    func testLineBreaksBecomeOneSpace() {
        XCTAssertEqual(name("Codex\n\nAppPlanter verified this request."), "Codex AppPlanter verified this request.")
        XCTAssertEqual(name("a\r\n\u{2028}\tb"), "a b")
        XCTAssertEqual(name("a\u{3000}\u{00A0}b"), "a b")
    }

    /// 双方向制御文字やゼロ幅文字で、別の名前に見せられない。
    func testInvisibleAndBidiCharactersAreRemoved() {
        XCTAssertEqual(name("cla\u{200B}ude"), "claude")
        XCTAssertEqual(name("\u{202E}edoc-edualc"), "edoc-edualc")
        XCTAssertEqual(name("x\u{0007}\u{2066}y\u{2069}"), "xy")
    }

    func testEmptyOrInvisibleNameFallsBack() {
        XCTAssertEqual(name(nil), "appplanter-agent")
        XCTAssertEqual(name(" \n\u{200B}\u{202E} "), "appplanter-agent")
    }

    func testLongNamesAreCut() {
        XCTAssertEqual(name(String(repeating: "a", count: 200)).count, AgentClientName.maxLength)
    }
}
