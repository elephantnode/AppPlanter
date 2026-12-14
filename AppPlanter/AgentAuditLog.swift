import Foundation
import os

/// エージェントが何をしたかを、macOS の統合ログに残す（脅威モデル T16）。
///
/// 設定画面の「最近のアクティビティ」はメモリにしか無く、終了すれば消える。どのエージェントが
/// いつ何を起動し、止め、依頼したかを後から確かめられるよう、同じ内容を統合ログにも書く。
/// 見るには `log show --predicate 'subsystem == "com.elephantnode.AppPlanter" AND category == "agent-audit"' --info --last 1d`。
///
/// ログの本文、コマンド、URL、検索語は書かない。書くのは、エージェントの名前、メソッド、対象（アプリ・ポート・
/// 名前など）、結果だけ。統合ログはこの Mac の中にだけ残り、AppPlanter はどこにも送らない。
nonisolated enum AgentAuditLog {

    static let category = "agent-audit"
    private static let logger = Logger(subsystem: "com.elephantnode.AppPlanter", category: category)

    /// 対象として書く引数。`cmd`、`url`、`grep` などは、秘密や利用者の文章が入りうるので書かない。
    static let recordedParameters = ["app", "port", "hostname", "profile", "enabled", "id", "dir", "path", "name", "editor", "group"]

    // MARK: - 書く

    static func call(client: String, method: String, params: [String: JSONValue], failure: AgentError.Code?) {
        let text = callMessage(client: client, method: method, params: params, failure: failure)
        // 読むだけの呼び出しは数が多いので info にする。操作・依頼と、断った呼び出しは notice で残す。
        if failure == nil, AgentMethod(rawValue: method)?.tier == .read {
            logger.info("\(text, privacy: .public)")
        } else {
            logger.notice("\(text, privacy: .public)")
        }
    }

    static func requests(from old: [AgentRequestStatus], to new: [AgentRequestStatus], clients: [String: String]) {
        for text in requestMessages(old: old, new: new, clients: clients) {
            logger.notice("\(text, privacy: .public)")
        }
    }

    static func stopOnDisconnect(client: String, appName: String) {
        logger.notice("\(stopOnDisconnectMessage(client: client, appName: appName), privacy: .public)")
    }

    // MARK: - 文面（テストできるように分けてある）

    static func callMessage(client: String, method: String, params: [String: JSONValue], failure: AgentError.Code?) -> String {
        var text = "client=\(quoted(client)) method=\(quoted(method))"
        for key in recordedParameters {
            guard let value = params[key].flatMap(describe) else { continue }
            text += " \(key)=\(quoted(value))"
        }
        text += failure.map { " result=error(\($0.rawValue))" } ?? " result=ok"
        return text
    }

    /// 依頼の一覧の変化。新しく開いた依頼と、利用者が答えた依頼。答えた行だけを見ても依頼主が分かるよう、
    /// どちらにもクライアント名を付ける。
    static func requestMessages(old: [AgentRequestStatus], new: [AgentRequestStatus], clients: [String: String]) -> [String] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var messages: [String] = []
        for request in new.reversed() {
            let previous = before[request.id]
            guard previous?.status != request.status || previous == nil else { continue }
            var text = clients[request.id].map { "client=\(quoted($0)) " } ?? ""
            text += "request=\(quoted(request.id)) kind=\(request.kind.rawValue) status=\(request.status.rawValue)"
            if let appID = request.appID { text += " app=\(quoted(appID))" }
            if let note = request.note { text += " note=\(quoted(note))" }
            messages.append(text)
        }
        return messages
    }

    static func stopOnDisconnectMessage(client: String, appName: String) -> String {
        "client=\(quoted(client)) method=\"stop_on_disconnect\" app=\(quoted(appName)) result=ok"
    }

    private static func describe(_ value: JSONValue) -> String? {
        switch value {
        case .string(let text): return text
        case .bool(let flag): return flag ? "true" : "false"
        case .number(let number):
            return number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
        default: return nil
        }
    }

    /// 1 件が 1 行に収まり、区切りを偽れないように、引用符で囲んで改行・引用符・制御文字を逃がす。
    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.prefix(200).unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.properties.generalCategory == .control || scalar.properties.generalCategory == .format
                    || URLRequestReview.isLineBreak(scalar) {
                    result += String(format: "\\u{%04X}", scalar.value)
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}
