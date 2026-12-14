import Foundation

/// エージェントが名乗る名前を、確認の画面と記録に出せる形にする（脅威モデル T20）。
///
/// 名前は MCP の `clientInfo` などから来る自己申告で、どんな文字でも入れられる。改行を入れれば
/// 確認ダイアログの見出しに偽の説明文を足せ、双方向制御文字（U+202E など）を入れれば別の名前に見せられる。
/// 承認はこの名前ごとに覚えるので、見た目の違う同じ名前や、同じ見た目の違う名前を作らせないことも大事。
/// そこで、改行と空白類は 1 つの空白にまとめ、見えない文字（`URLRequestReview.isInvisible`）は取り除く。
nonisolated enum AgentClientName {

    static let maxLength = 80

    static func sanitized(_ raw: String?, fallback: String) -> String {
        var scalars = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in (raw ?? "").unicodeScalars {
            if scalar == " " || scalar == "\t" || URLRequestReview.isLineBreak(scalar)
                || scalar.properties.generalCategory == .spaceSeparator {
                pendingSpace = !scalars.isEmpty
                continue
            }
            if URLRequestReview.isInvisible(scalar) { continue }
            if pendingSpace { scalars.append(" ") }
            pendingSpace = false
            scalars.append(scalar)
        }
        let name = String(scalars)
        return name.isEmpty ? fallback : String(name.prefix(maxLength))
    }
}
