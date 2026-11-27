import Foundation

/// フォルダを直接受け取れないエディタを「開くスクリプト」で開くための純粋な処理。
///
/// `NSWorkspace.open(_:withApplicationAt:)` はアプリを起動するだけで、渡したフォルダを
/// 開くかどうかはアプリ次第。Orca のようにフォルダを受け付けず、専用 CLI を
/// 使う必要があるツールのために、エディタごとにシェルスクリプトを持たせる。
///
/// スクリプトには `$1` にプロジェクトのフォルダ、`$2` にエディタの .app のパスを
/// 位置引数で渡す。文字列に埋め込むと、`'` や `$` を含むパスがコマンドとして
/// 解釈されてしまうため。
enum EditorOpenScript {
    /// `zsh -c` の `$0` に入る名前。エラーメッセージの先頭に出る。
    nonisolated static let scriptName = "appplanter-open"

    /// CLI が起動待ちで固まったときに諦めるまでの秒数。
    /// `orca open` はランタイムが使えるようになるまで待つので、短すぎると失敗する。
    nonisolated static let defaultTimeout: TimeInterval = 60

    // MARK: - プリセット

    nonisolated static let orcaBundleIdentifier = "com.stablyai.orca"

    /// Orca は open-file を Markdown にしか使わず、フォルダは黙って捨てる。
    /// 同梱 CLI でリポジトリとして登録し（登録済みなら何もしない）、そのプロジェクトの
    /// ターミナルに切り替えることで表示を移す。CLI には既存ワークツリーを直接
    /// 表示する手段が無く、ターミナルの切り替えが画面を移す唯一の経路。
    /// ターミナルが無いときだけ作る（毎回作ると増え続ける）。
    nonisolated static let orcaScript = """
    orca="$2/Contents/Resources/bin/orca"
    "$orca" open || exit
    "$orca" repo add --path "$1" || exit
    handle=$("$orca" terminal list --worktree "path:$1" | grep -o 'term_[0-9a-f-]*' | head -n 1)
    if [ -n "$handle" ]; then
      "$orca" terminal switch --terminal "$handle"
    else
      "$orca" terminal create --worktree "path:$1" --focus
    fi
    """

    nonisolated static func presetScript(forBundleIdentifier bundleIdentifier: String?) -> String? {
        switch bundleIdentifier {
        case orcaBundleIdentifier: orcaScript
        default: nil
        }
    }

    nonisolated static func presetScript(forAppAt appURL: URL) -> String? {
        presetScript(forBundleIdentifier: Bundle(url: appURL)?.bundleIdentifier)
    }

    // MARK: - フォルダを受け取れるか

    /// `CFBundleDocumentTypes` にフォルダを含む型が宣言されているか。
    ///
    /// 宣言が無くても開けるアプリはあり得るので、これは警告を出すための目安であって、
    /// 開き方を自動で切り替える根拠にはしない。
    nonisolated static func acceptsFolders(infoDictionary: [String: Any]) -> Bool {
        let folderTypes: Set<String> = ["public.folder", "public.directory", "public.item"]
        let folderOSTypes: Set<String> = ["fold", "****"]

        let documentTypes = infoDictionary["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        return documentTypes.contains { type in
            let contentTypes = type["LSItemContentTypes"] as? [String] ?? []
            let osTypes = type["CFBundleTypeOSTypes"] as? [String] ?? []
            return contentTypes.contains(where: folderTypes.contains)
                || osTypes.contains(where: folderOSTypes.contains)
        }
    }

    /// アプリが見つからないときは true を返す。見つからないことは別の警告で伝わる。
    nonisolated static func acceptsFolders(appAt appURL: URL) -> Bool {
        guard let info = Bundle(url: appURL)?.infoDictionary else { return true }
        return acceptsFolders(infoDictionary: info)
    }

    // MARK: - 実行

    nonisolated static func makeProcess(
        script: String,
        folder: String,
        appPath: String,
        environment: [String: String]
    ) -> (process: Process, pipe: Pipe) {
        // フォルダとアプリのパスは位置引数（$1, $2）で渡す。スクリプト本文に埋め込むと、
        // ' や $ を含むフォルダ名がコマンドとして実行されてしまう。
        ProcessExecutionController.makeShellProcess(
            arguments: ["-c", script, scriptName, folder, appPath],
            directory: folder,
            environment: environment
        )
    }

    /// スクリプトを実行して終わるまで待つ。成功なら nil、失敗ならユーザーに見せる文面を返す。
    ///
    /// サブプロセスの終了を同期的に待つので、メインスレッドで呼んではいけない。
    nonisolated static func run(
        script: String,
        folder: String,
        appPath: String,
        environment: [String: String],
        timeout: TimeInterval = defaultTimeout
    ) -> String? {
        let (process, pipe) = makeProcess(script: script, folder: folder, appPath: appPath, environment: environment)

        do {
            try process.run()
        } catch {
            return error.localizedDescription
        }

        // タイムアウトでは zsh だけでなく CLI ごと止める。Process は子を新しい
        // プロセスグループに入れるので、グループ宛てに送れば配下もまとめて届く。
        // 子だけ残るとパイプの書き込み側が閉じず、下の読み取りが返ってこない。
        let pid = process.processIdentifier
        let state = RunState()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            // 読み切った後は pid が再利用されている可能性があるので送らない。
            guard state.markTimedOutIfRunning() else { return }
            kill(-pid, SIGTERM)
        }

        // 出力がパイプの容量を超えると子が書き込みで止まるので、終了待ちより先に読み切る。
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        state.markFinished()
        process.waitUntilExit()

        let output = String(decoding: data, as: UTF8.self)
        if state.timedOut {
            return failureMessage(output: output, timedOutAfter: timeout)
        }
        guard process.terminationStatus == 0 else {
            return failureMessage(output: output, exitStatus: process.terminationStatus)
        }
        return nil
    }

    // MARK: - エラー文面

    /// 出力の末尾に原因が出ることが多いので、長いときは後ろを残す。
    nonisolated static let maxOutputLength = 1_000

    nonisolated static func trimmedOutput(_ output: String) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > maxOutputLength else { return trimmed }
        return "…" + trimmed.suffix(maxOutputLength)
    }

    nonisolated static func failureMessage(output: String, exitStatus: Int32) -> String {
        let summary = String(format: String(localized: "The open script exited with status %d."), Int(exitStatus))
        let detail = trimmedOutput(output)
        return detail.isEmpty ? summary : summary + "\n\n" + detail
    }

    nonisolated static func failureMessage(output: String, timedOutAfter timeout: TimeInterval) -> String {
        let summary = String(format: String(localized: "The open script did not finish within %d seconds."), Int(timeout))
        let detail = trimmedOutput(output)
        return detail.isEmpty ? summary : summary + "\n\n" + detail
    }
}

/// タイムアウトのタイマーと実行中のスレッドで共有する状態。
private nonisolated final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var didTimeOut = false

    /// まだ終わっていなければタイムアウト扱いにして true を返す。
    func markTimedOutIfRunning() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return false }
        didTimeOut = true
        return true
    }

    func markFinished() {
        lock.lock()
        finished = true
        lock.unlock()
    }

    var timedOut: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didTimeOut
    }
}
