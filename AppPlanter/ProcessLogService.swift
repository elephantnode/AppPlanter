import Foundation

enum ProcessLogService {
    static let maxLogBytes = 200_000

    static func logFileName(for appName: String) -> String {
        let safe = appName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return "\(safe).log"
    }

    static func append(_ text: String, to existing: String) -> String {
        var merged = existing + text
        guard merged.utf8.count > maxLogBytes else { return merged }

        let excess = merged.utf8.count - maxLogBytes
        var idx = merged.utf8.index(merged.utf8.startIndex, offsetBy: excess)
        if let newline = merged[idx...].firstIndex(of: "\n") {
            idx = merged.utf8.index(after: newline)
        }

        merged = "[... 古いログは省略されました ...]\n" + merged[idx...]
        return merged
    }

    static func systemLine(_ line: String) -> String {
        line + "\n"
    }
}
