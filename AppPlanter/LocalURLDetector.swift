import Foundation

enum LocalURLDetector {
    private static let patterns: [(regex: NSRegularExpression, captureGroup: Int)] = {
        let defs: [(String, Int)] = [
            (#"https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0)(?::\d+)?(?:/[^\s]*)?"#, 0),
            (#"Local:\s*(https?://[^\s]+)"#, 1),
            (#"Network:\s*(https?://[^\s]+)"#, 1),
        ]
        return defs.compactMap { pattern, captureGroup in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, captureGroup)
        }
    }()

    static func firstURL(in text: String) -> String? {
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)

        for (regex, captureGroup) in patterns {
            guard let match = regex.firstMatch(in: text, range: range) else { continue }
            let matchRange = captureGroup < match.numberOfRanges ? match.range(at: captureGroup) : match.range(at: 0)
            guard matchRange.location != NSNotFound,
                  let swiftRange = Range(matchRange, in: text) else { continue }

            let detected = String(text[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !detected.isEmpty else { continue }
            return detected.replacingOccurrences(of: "0.0.0.0", with: "localhost")
        }

        return nil
    }
}
