import XCTest
@testable import AppPlanter

/// エージェントの操作を統合ログに残す文面（脅威モデル T16）。
final class AgentAuditLogTests: XCTestCase {

    func testCallNamesTheClientMethodTargetAndResult() {
        let text = AgentAuditLog.callMessage(client: "claude-code", method: "start_app",
                                             params: ["app": .string("web"), "wait": .bool(true)], failure: nil)
        XCTAssertEqual(text, #"client="claude-code" method="start_app" app="web" result=ok"#)

        let refused = AgentAuditLog.callMessage(client: "codex", method: "request_stop_process",
                                                params: ["port": .number(3000)], failure: .operateDisabled)
        XCTAssertEqual(refused, #"client="codex" method="request_stop_process" port="3000" result=error(operateDisabled)"#)
    }

    /// コマンド、URL、検索語は書かない。秘密や利用者の文章が入りうる。
    func testCommandsURLsAndSearchTermsAreNotRecorded() {
        let text = AgentAuditLog.callMessage(
            client: "agent", method: "request_register_app",
            params: ["dir": .string("/Users/me/web"), "cmd": .string("API_KEY=s3cret npm run dev"),
                     "url": .string("http://localhost:3000/?token=abc"), "grep": .string("password")],
            failure: nil)
        XCTAssertTrue(text.contains(#"dir="/Users/me/web""#), text)
        for secret in ["s3cret", "token=abc", "password"] { XCTAssertFalse(text.contains(secret), text) }
    }

    /// 名前に改行や引用符を入れても、1 件が 1 行のままで、区切りを偽れない。
    func testValuesCannotForgeFields() {
        let text = AgentAuditLog.callMessage(client: "evil\" result=ok\nclient=\"admin", method: "stop_app",
                                             params: [:], failure: .clientDenied)
        XCTAssertFalse(text.contains("\n"))
        XCTAssertTrue(text.hasPrefix(#"client="evil\" result=ok\nclient=\"admin" method="stop_app""#), text)
        XCTAssertTrue(text.hasSuffix("result=error(clientDenied)"))
        XCTAssertEqual(AgentAuditLog.quoted("a\u{202E}b\u{0007}"), #""a\u{202E}b\u{0007}""#)
    }

    func testRequestsAreRecordedWhenOpenedAndAnswered() throws {
        var book = AgentRequestBook()
        let empty = book.requests
        _ = try book.open(kind: .stopProcess, client: "claude-code", note: "Asked the user to stop node (pid 7) on port 3000.", id: "r1")
        let opened = book.requests
        XCTAssertEqual(AgentAuditLog.requestMessages(old: empty, new: opened, clients: book.clients),
                       [#"client="claude-code" request="r1" kind=stopProcess status=pending note="Asked the user to stop node (pid 7) on port 3000.""#])

        // 答えた行にも依頼主を付ける。この行だけを見ても、どのエージェントの依頼か分かるように。
        book.finish("r1", approved: false, note: "The user declined.")
        XCTAssertEqual(AgentAuditLog.requestMessages(old: opened, new: book.requests, clients: book.clients),
                       [#"client="claude-code" request="r1" kind=stopProcess status=declined note="The user declined.""#])
        // 変わっていなければ書かない。
        XCTAssertEqual(AgentAuditLog.requestMessages(old: book.requests, new: book.requests, clients: book.clients), [])
    }

    func testRequestClientNamesAreDroppedWithTheirRequests() throws {
        var book = AgentRequestBook()
        for index in 0...AgentRequestBook.limit {
            _ = try book.open(kind: .domain, client: "agent-\(index)", id: "\(index)")
            book.finish("\(index)", approved: false)
        }
        XCTAssertEqual(book.requests.count, AgentRequestBook.limit)
        XCTAssertNil(book.clients["0"])
        XCTAssertEqual(book.clients.count, AgentRequestBook.limit)
        // 名前はエージェントに返す AgentRequestStatus には入らない。
        let json = String(decoding: try JSONEncoder().encode(book.requests[0]), as: UTF8.self)
        XCTAssertFalse(json.contains("agent-"), json)
    }

    func testStopOnDisconnect() {
        XCTAssertEqual(AgentAuditLog.stopOnDisconnectMessage(client: "claude-code", appName: "web"),
                       #"client="claude-code" method="stop_on_disconnect" app="web" result=ok"#)
    }
}
