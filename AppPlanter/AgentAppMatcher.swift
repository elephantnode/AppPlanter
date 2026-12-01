import Foundation

/// エージェントが指したアプリを、登録アプリの中から探す。
nonisolated enum AgentAppMatcher {

    enum Match: Equatable {
        case found(DevApp)
        /// 同じだけ当てはまるアプリが複数ある。
        case ambiguous([DevApp])
        case none
    }

    /// 名前か id でアプリを探す。id は完全一致、名前は大文字と小文字を区別しない完全一致。
    static func app(named reference: String, in apps: [DevApp]) -> Match {
        let trimmed = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: trimmed), let app = apps.first(where: { $0.id == id }) {
            return .found(app)
        }
        let hits = apps.filter { $0.name.compare(trimmed, options: .caseInsensitive) == .orderedSame }
        switch hits.count {
        case 0: return .none
        case 1: return .found(hits[0])
        default: return .ambiguous(hits)
        }
    }

    /// `path` を含む作業フォルダのアプリ。いちばん深い（パスの要素が多い）フォルダのものを選ぶ。
    ///
    /// エージェントは自分の作業フォルダしか知らないので、それがどの登録アプリかを決める入り口になる。
    /// 比べるのはパスの要素単位なので、`/a/b` は `/a/bc` に当てはまらない。シンボリックリンクは解く。
    static func app(containing path: String, in apps: [DevApp], resolve: (String) -> String = resolvedPath) -> Match {
        let target = components(resolve(path))
        guard !target.isEmpty else { return .none }

        var best: [DevApp] = []
        var bestDepth = -1
        for app in apps {
            let folder = components(resolve(app.workingDirectory))
            guard !folder.isEmpty, folder.count <= target.count,
                  Array(target.prefix(folder.count)) == folder else { continue }
            if folder.count > bestDepth {
                best = [app]
                bestDepth = folder.count
            } else if folder.count == bestDepth {
                best.append(app)
            }
        }
        switch best.count {
        case 0: return .none
        case 1: return .found(best[0])
        default: return .ambiguous(best)
        }
    }

    /// `~` を展開し、`.` や `..` とシンボリックリンクを解いた絶対パス。
    ///
    /// `resolvingSymlinksInPath` は、パスのどこかが存在しないとリンクを解かずに返す。エージェントは
    /// まだ無いファイルのパスを渡すこともあるので、存在するいちばん近い親までさかのぼって解き、残りを付け直す。
    static func resolvedPath(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        var existing = URL(fileURLWithPath: expanded).standardizedFileURL
        var missing: [String] = []
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        var resolved = existing.resolvingSymlinksInPath()
        for component in missing { resolved.appendPathComponent(component) }
        return resolved.path
    }

    private static func components(_ path: String) -> [String] {
        guard path.hasPrefix("/") else { return [] }
        return path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }
}
