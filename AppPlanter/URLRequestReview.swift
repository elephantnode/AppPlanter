import Foundation

/// `appplanter://` で届いた登録の要求について、確認シートで知らせること（SEC-04）。
///
/// URL スキームは同じ Mac のどのアプリや Web ページからも開けるので、確認シートが唯一の防壁になる。
/// 見落としやすいもの（1 行の欄に隠れる改行、見えない文字、危険なコマンド、既存のアプリと同じフォルダ）は、
/// Add を押す前から目に入るようにする。何かを禁止するものではなく、判断は利用者に任せる。
enum URLRequestReview {
    enum Concern: Equatable {
        /// 改行がある。zsh は 2 行目以降も別のコマンドとして実行する。
        case commandHasLineBreaks
        /// 制御文字や、文字の向きを変える・幅の無い文字など、画面に見えない文字がある。
        case commandHasInvisibleCharacters
        /// 長くて欄に収まらない。続きは欄の中をスクロールしないと見えない。
        case commandIsLong
        /// `ShellCommandValidator` の警告。
        case dangerousCommand(String)
        /// 同じフォルダのアプリがある（既存のアプリの名前）。
        case sameDirectory(String)

        var message: String {
            switch self {
            case .commandHasLineBreaks:
                String(localized: "The command has more than one line. Every line runs as a separate command.")
            case .commandHasInvisibleCharacters:
                String(localized: "The command contains characters that are not visible. What runs may differ from what you see.")
            case .commandIsLong:
                String(localized: "The command is long and may not be shown in full. Scroll through the whole command before adding it.")
            case .dangerousCommand(let reason):
                reason
            case .sameDirectory(let name):
                String(format: String(localized: "“%@” already uses this folder."), name)
            }
        }
    }

    static func concerns(workingDirectory: String, shellCommand: String, existingApps: [DevApp]) -> [Concern] {
        var concerns: [Concern] = []
        let command = shellCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if command.unicodeScalars.contains(where: isLineBreak) {
            concerns.append(.commandHasLineBreaks)
        }
        if command.unicodeScalars.contains(where: isInvisible) {
            concerns.append(.commandHasInvisibleCharacters)
        }
        if command.count > longCommandLength {
            concerns.append(.commandIsLong)
        }
        if !command.isEmpty {
            concerns += ShellCommandValidator.warnings(for: command).map { .dangerousCommand($0.reason) }
        }

        // 同じ名前は注意ではなく、シートが追加させない（`AppNameConflict`）。
        let directory = normalizedPath(workingDirectory)
        if !directory.isEmpty,
           let same = existingApps.first(where: { normalizedPath($0.workingDirectory) == directory }) {
            concerns.append(.sameDirectory(same.name))
        }
        return concerns
    }

    nonisolated static func isLineBreak(_ scalar: Unicode.Scalar) -> Bool {
        ["\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"].contains(scalar)
    }

    /// これより長いコマンドは、確認シートの欄（最大 10 行）に収まらないことがある。
    /// 前を無害に見せ、実行させたい部分を欄の外へ押し出す手口を知らせる（ふつうの空白を大量にはさむ場合も含む）。
    nonisolated static let longCommandLength = 400

    /// 画面に何も表示されないか、ふつうの空白と見分けられない文字。
    ///
    /// zsh は U+0020 とタブ以外の空白（U+00A0、U+3000 など）を区切りとして扱わず、ただの文字として実行する。
    /// 空白に見える文字で欄を埋めると、後ろに続く部分が見えないまま実行される。
    /// タブは見えるので含めない。改行は `isLineBreak` で別に知らせる。
    nonisolated static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "\t" || scalar == " " || isLineBreak(scalar) { return false }
        let properties = scalar.properties
        // U+3164 などのフィラー、異体字セレクタ、結合書記素接続子（CGJ）など、表示されない文字。
        if properties.isDefaultIgnorableCodePoint { return true }
        // 点字の空白。記号（So）だが、空白に見える。
        if scalar == "\u{2800}" { return true }
        switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator,
             .spaceSeparator, .privateUse, .unassigned, .surrogate:
            return true
        default:
            return false
        }
    }

    nonisolated private static func normalizedPath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }
}
