import Foundation

/// 設定の読み込みで新しく入るコマンドのうち、起動する前に見てほしいもの（脅威モデル T18、SEC-12）。
///
/// バックアップのファイルは、ほかの人や別の Mac から受け取ることもある。読み込みでは何も実行しないが、
/// 入ったコマンドはアプリの開始（エディタならフォルダを開く操作）で、この Mac のあなたの権限で動く。
/// URL スキームの確認シート（`URLRequestReview`）と同じ観点で、読み込む前の確認に並べる。
/// 何かを止めるものではなく、判断は利用者に任せる。
enum ImportCommandReview {

    struct Item: Equatable {
        enum Kind: Equatable {
            case app
            case editor
        }

        let kind: Kind
        let name: String
        let concerns: [URLRequestReview.Concern]

        /// 確認の画面に出す 1 行。コマンドそのものは長くなりうるので、名前と理由だけ。
        var line: String {
            "• \(name): " + concerns.map(\.message).joined(separator: " ")
        }
    }

    /// 確認に並べる件数の上限。残りの数は別に示す。コマンドは読み込み後も各アプリの編集で全文を見られる。
    static let shownLimit = 10

    /// `outcome` で新しく入るか、中身が変わるアプリとエディタのうち、注意のあるもの。
    ///
    /// いま登録されているものと同じフォルダ・同じコマンドのアプリ、同じスクリプトのエディタは、
    /// すでにあなたが使っているものなので並べない。
    static func items(in outcome: SettingsBackup.ImportOutcome, current: SettingsBackup.CurrentSettings) -> [Item] {
        let knownApps = Set(current.apps.map { appKey($0.workingDirectory, $0.shellCommand) })
        let apps = outcome.apps.compactMap { app -> Item? in
            guard !knownApps.contains(appKey(app.workingDirectory, app.shellCommand)) else { return nil }
            let concerns = commandConcerns(app.shellCommand)
            return concerns.isEmpty ? nil : Item(kind: .app, name: app.name, concerns: concerns)
        }

        let currentEditors = current.editors + [current.preferredTerminal].compactMap { $0 }
        let knownScripts = Set(currentEditors.compactMap(\.openScript))
        var seenScripts = Set<String>()
        let incomingEditors = outcome.editors + [outcome.preferredTerminal].compactMap { $0 }
        let editors = incomingEditors.compactMap { editor -> Item? in
            guard let script = editor.openScript, !script.isEmpty, !knownScripts.contains(script),
                  seenScripts.insert(script).inserted else { return nil }
            let concerns = commandConcerns(script)
            return concerns.isEmpty ? nil : Item(kind: .editor, name: editor.name, concerns: concerns)
        }
        return apps + editors
    }

    /// 確認の画面に足す文。注意が無ければ nil。
    static func confirmationText(for items: [Item]) -> String? {
        guard !items.isEmpty else { return nil }
        var lines = [String(localized: "Check these commands before you start the apps. Nothing runs during the import, but the commands run with your permissions when you start an app or open a folder with an editor.")]
        lines += items.prefix(shownLimit).map(\.line)
        if items.count > shownLimit {
            lines.append(String(format: String(localized: "And %lld more with warnings. You can read every command in the app's or editor's settings after the import."),
                                Int64(items.count - shownLimit)))
        }
        return lines.joined(separator: "\n")
    }

    /// コマンドだけについての注意。長さは、読み込みの後に各アプリの編集で全文を確かめられるので数えない。
    static func commandConcerns(_ command: String) -> [URLRequestReview.Concern] {
        URLRequestReview.concerns(workingDirectory: "", shellCommand: command, existingApps: [])
            .filter { $0 != .commandIsLong }
    }

    private static func appKey(_ directory: String, _ command: String) -> String {
        var path = directory.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path.lowercased() + "\u{0}" + command
    }
}
