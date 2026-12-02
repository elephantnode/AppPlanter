import Foundation

/// `appplanter://add?...` から取り出した、まだ登録されていない入力値。
///
/// `DevApp` ではなく別型なのが要点。URL の中身は外部入力なので、
/// 人が確認シートで承認するまで登録データにはしない。
struct DevAppDraft: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var workingDirectory: String
    var shellCommand: String
    var localURL: String?
    /// グループは **名前** で受ける。CLI に UUID を打たせるのは非現実的なため。
    /// 実在するグループへの解決は、`GroupRegistryStore` を持つ View 側で行う。
    var groupName: String?
    var showsInMenuBar: Bool
    /// 登録を依頼した AI エージェントの名前（自己申告）。URL スキームから来たものは nil。
    var requester: String? = nil
}

enum URLCommand: Equatable {
    case addApp(DevAppDraft)
}

enum URLCommandError: LocalizedError, Equatable {
    case unsupportedScheme(String)
    case unknownAction(String)
    case missingParameter(String)
    case relativeWorkingDirectory(String)
    case invalidLocalURL(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedScheme(let scheme):
            return String(format: String(localized: "Unsupported URL scheme: %@"), scheme)
        case .unknownAction(let action):
            return String(format: String(localized: "Unknown command: %@"), action)
        case .missingParameter(let name):
            return String(format: String(localized: "Required parameter is missing: %@"), name)
        case .relativeWorkingDirectory(let path):
            return String(format: String(localized: "The working directory must be an absolute path: %@"), path)
        case .invalidLocalURL(let message):
            return message
        }
    }
}

/// URL スキームで受け取ったコマンドの解析。純粋なので main actor 抜きでテストできる。
///
/// 呼び出し元が誰であれ（ターミナルの `open`、Web ページ、他アプリ）ここは値を組み立てるだけで、
/// 登録そのものは行わない。実際の副作用は確認シートを経てからになる。
enum URLCommandParser {
    nonisolated static let scheme = "appplanter"

    static func parse(_ url: URL) throws -> URLCommand {
        guard let urlScheme = url.scheme?.lowercased(), urlScheme == scheme else {
            throw URLCommandError.unsupportedScheme(url.scheme ?? "")
        }

        // appplanter://add?... なら host、appplanter:add?... なら path に入る。
        let action = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()

        switch action {
        case "add":
            return .addApp(try parseAddApp(url))
        default:
            throw URLCommandError.unknownAction(action)
        }
    }

    // MARK: - add

    private static func parseAddApp(_ url: URL) throws -> DevAppDraft {
        let items = queryItems(of: url)

        guard let rawDirectory = value(of: "dir", in: items), !rawDirectory.isEmpty else {
            throw URLCommandError.missingParameter("dir")
        }

        let workingDirectory = try normalizedDirectory(rawDirectory)

        let name: String = {
            if let given = value(of: "name", in: items)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !given.isEmpty {
                return given
            }
            return URL(fileURLWithPath: workingDirectory).lastPathComponent
        }()

        guard !name.isEmpty, name != "/" else {
            throw URLCommandError.missingParameter("name")
        }

        let localURL = value(of: "url", in: items)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let localURL, !localURL.isEmpty,
           let message = LocalURLValidator.validationMessage(for: localURL) {
            throw URLCommandError.invalidLocalURL(message)
        }

        let groupName = value(of: "group", in: items)?.trimmingCharacters(in: .whitespacesAndNewlines)

        return DevAppDraft(
            name: name,
            workingDirectory: workingDirectory,
            shellCommand: value(of: "cmd", in: items)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            localURL: (localURL?.isEmpty ?? true) ? nil : localURL,
            groupName: (groupName?.isEmpty ?? true) ? nil : groupName,
            showsInMenuBar: boolValue(of: "menu", in: items) ?? true
        )
    }

    /// `~` を展開し、`..` を畳んで絶対パスに正規化する。
    ///
    /// **存在確認はしない。** ここで弾くと「タイポを直して登録し直す」ができなくなる。
    /// 実在しないディレクトリは確認シートに出て人が見るし、最終的には
    /// `ProcessManager.validateBeforeLaunch` が起動時に弾く。
    private static func normalizedDirectory(_ rawValue: String) throws -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (trimmed as NSString).expandingTildeInPath

        guard expanded.hasPrefix("/") else {
            throw URLCommandError.relativeWorkingDirectory(trimmed)
        }

        return URL(fileURLWithPath: expanded).standardizedFileURL.path
    }

    // MARK: - クエリ取り出し

    private static func queryItems(of url: URL) -> [URLQueryItem] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    private static func value(of name: String, in items: [URLQueryItem]) -> String? {
        items.last { $0.name == name }?.value
    }

    private static func boolValue(of name: String, in items: [URLQueryItem]) -> Bool? {
        guard let raw = value(of: name, in: items)?.lowercased() else { return nil }
        switch raw {
        case "0", "false", "no", "off": return false
        default: return true
        }
    }
}
