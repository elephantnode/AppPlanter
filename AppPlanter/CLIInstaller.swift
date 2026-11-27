import Foundation

/// `plant` コマンドのインストール判定とコピー。
///
/// インストール状態を「決め打ちの場所にファイルがあるか」ではなく
/// 「ログインシェルの PATH 上に `plant` があるか」で見るのが要点。
/// ユーザーが知りたいのは結局そこだし、設置場所を UserDefaults に
/// 覚えさせずに済むので、バックアップ対象の設定も増えない。
nonisolated enum CLIInstaller {
    /// PATH に置かれるときのコマンド名。バンドル内は `plant.sh`。
    static let commandName = "plant"
    static let bundledResourceName = "plant"
    static let bundledResourceExtension = "sh"

    enum InstallState: Equatable {
        /// PATH 上に見つからない。
        case notInstalled
        /// PATH 上にあり、同梱スクリプトと同じ内容。
        case upToDate(URL)
        /// PATH 上にあるが内容が古い（アプリを更新した後など）。
        case outdated(URL)

        var installedURL: URL? {
            switch self {
            case .notInstalled: nil
            case .upToDate(let url), .outdated(let url): url
            }
        }
    }

    enum InstallError: LocalizedError, Equatable {
        case bundledScriptMissing
        case copyFailed(String)

        var errorDescription: String? {
            switch self {
            case .bundledScriptMissing:
                return String(localized: "The bundled plant script could not be found in AppPlanter.app.")
            case .copyFailed(let message):
                return message
            }
        }
    }

    /// 既定の設置先。管理者権限が要らないので `/usr/local/bin` ではなくここ。
    static var defaultDestinationDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
    }

    static func bundledScriptURL(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: bundledResourceName, withExtension: bundledResourceExtension)
    }

    // MARK: - 判定（純粋）

    /// `PATH` 環境変数をディレクトリの配列にする。空要素は捨てる。
    static func searchPaths(fromPathVariable path: String?) -> [String] {
        guard let path else { return [] }
        return path.components(separatedBy: ":").filter { !$0.isEmpty }
    }

    /// PATH 上の `plant` を探し、同梱スクリプトと内容を突き合わせる。
    static func state(
        searchPaths: [String],
        bundledScript: URL?,
        fileManager: FileManager = .default
    ) -> InstallState {
        guard let installed = installedCommandURL(searchPaths: searchPaths, fileManager: fileManager) else {
            return .notInstalled
        }

        guard
            let bundledScript,
            let bundledData = try? Data(contentsOf: bundledScript),
            let installedData = try? Data(contentsOf: installed)
        else {
            // 比べられないときは、あるものを最新扱いにして無用な更新を促さない。
            return .upToDate(installed)
        }

        return bundledData == installedData ? .upToDate(installed) : .outdated(installed)
    }

    /// AppPlanter が入れた `plant` か。同梱のものと同じ内容か、古い版の同梱スクリプトの目印を含む。
    ///
    /// 「元に戻す」で消してよいかの判定に使う。同じ名前の別のコマンドは消さない。
    static func isAppPlanterScript(at url: URL, bundledScript: URL?) -> Bool {
        guard let installed = try? Data(contentsOf: url) else { return false }
        if let bundledScript, let bundled = try? Data(contentsOf: bundledScript), bundled == installed { return true }
        return String(decoding: installed, as: UTF8.self).contains(appPlanterScriptMarker)
    }

    /// 同梱スクリプトに必ずある行。`CLIInstallerTests` が同梱スクリプトと突き合わせる。
    static let appPlanterScriptMarker = #"readonly SCHEME="\#(URLCommandParser.scheme)""#

    static func installedCommandURL(
        searchPaths: [String],
        fileManager: FileManager = .default
    ) -> URL? {
        for directory in searchPaths {
            let candidate = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath)
                .appendingPathComponent(commandName)
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// その設置先が PATH に入っているか。入っていなければ、コピーしても
    /// コマンド名では呼べないので、UI 側で `.zshrc` への追記を案内する。
    static func isOnSearchPath(_ directory: URL, searchPaths: [String]) -> Bool {
        let target = directory.standardizedFileURL.path
        return searchPaths.contains {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL.path == target
        }
    }

    /// `.zshrc` に足してもらう行。
    static func pathExportLine(for directory: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let path = directory.standardizedFileURL.path
        let shown = path.hasPrefix(home + "/") ? "$HOME" + path.dropFirst(home.count) : path
        return "export PATH=\"\(shown):$PATH\""
    }

    // MARK: - インストール

    /// 同梱スクリプトを設置先へコピーし、実行権限を付ける。
    ///
    /// シンボリックリンクにはしない。バンドル内へのリンクに `chmod` すると
    /// リンク先（署名済みの本体）のパーミッションが変わってしまう。
    @discardableResult
    static func install(
        bundledScript: URL?,
        into directory: URL,
        fileManager: FileManager = .default
    ) throws -> URL {
        guard let bundledScript, fileManager.fileExists(atPath: bundledScript.path) else {
            throw InstallError.bundledScriptMissing
        }

        let destination = directory.appendingPathComponent(commandName)

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            // コピー前に消す。上書きコピーは copyItem では失敗する。
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: bundledScript, to: destination)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
        } catch {
            throw InstallError.copyFailed(error.localizedDescription)
        }

        return destination
    }

    static func uninstall(at url: URL, fileManager: FileManager = .default) throws {
        do {
            try fileManager.removeItem(at: url)
        } catch {
            throw InstallError.copyFailed(error.localizedDescription)
        }
    }
}
