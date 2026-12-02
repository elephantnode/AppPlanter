import Foundation

/// git の worktree を見分ける。git のコマンドは呼ばず、`.git` ファイルと `HEAD` だけを読む。
///
/// worktree の作業フォルダには、`.git` がフォルダではなくファイルとして置かれ、中身は
/// `gitdir: <元のリポジトリ>/.git/worktrees/<名前>` になっている。submodule も `.git` ファイルを
/// 持つが、中身は `.git/modules/…` を指すので worktree とは扱わない。
nonisolated enum GitWorktree {

    struct Info: Equatable, Sendable {
        /// worktree の作業フォルダ（`.git` ファイルがあるフォルダ）。
        var worktreeDirectory: String
        /// 元のリポジトリの作業フォルダ。
        var mainDirectory: String
        /// チェックアウトしているブランチ。detached HEAD なら nil。
        var branch: String?
    }

    /// `path` から上へたどり、最初に見つけた `.git` が worktree のものなら、その情報を返す。
    static func inspect(path: String, fileManager: FileManager = .default) -> Info? {
        var directory = URL(fileURLWithPath: AgentAppMatcher.resolvedPath(path), isDirectory: true)
        while true {
            let dotGit = directory.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: dotGit.path, isDirectory: &isDirectory) {
                // 最初に見つけた .git で決める。フォルダなら通常のリポジトリ（worktree ではない）。
                guard !isDirectory.boolValue else { return nil }
                return worktree(dotGitFile: dotGit, in: directory)
            }
            guard directory.path != "/" else { return nil }
            directory.deleteLastPathComponent()
        }
    }

    private static func worktree(dotGitFile: URL, in directory: URL) -> Info? {
        guard let contents = try? String(contentsOf: dotGitFile, encoding: .utf8),
              let line = contents.split(whereSeparator: \.isNewline).first,
              line.hasPrefix("gitdir:") else { return nil }
        let rawGitDir = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        guard !rawGitDir.isEmpty else { return nil }
        let gitDir = rawGitDir.hasPrefix("/")
            ? URL(fileURLWithPath: rawGitDir).standardizedFileURL
            : directory.appendingPathComponent(rawGitDir).standardizedFileURL

        // <main>/.git/worktrees/<name> の形でなければ worktree ではない（submodule など）。
        let worktreesFolder = gitDir.deletingLastPathComponent()
        let mainGitDir = worktreesFolder.deletingLastPathComponent()
        guard worktreesFolder.lastPathComponent == "worktrees", mainGitDir.lastPathComponent == ".git" else { return nil }

        return Info(
            worktreeDirectory: directory.standardizedFileURL.path,
            mainDirectory: mainGitDir.deletingLastPathComponent().path,
            branch: branch(gitDir: gitDir)
        )
    }

    private static func branch(gitDir: URL) -> String? {
        guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "ref: refs/heads/"
        guard trimmed.hasPrefix(prefix) else { return nil }
        let name = String(trimmed.dropFirst(prefix.count))
        return name.isEmpty ? nil : name
    }

    /// 派生アプリの名前。`<アプリ> (<ブランチ>)`。ブランチが無ければ worktree のフォルダ名を使う。
    static func derivedName(appName: String, info: Info) -> String {
        "\(appName) (\(info.branch ?? URL(fileURLWithPath: info.worktreeDirectory).lastPathComponent))"
    }
}

extension AgentPortConflict {
    /// `base` の次から、待ち受けに使われていないポート。見つからなければ nil。
    nonisolated static func freePort(after base: Int?, ports: [PortInfo], limit: Int = 100) -> Int? {
        guard let base, base > 0 else { return nil }
        let used = Set(ports.map(\.port))
        return (base + 1...min(base + limit, 65_535)).first { !used.contains($0) }
    }
}
