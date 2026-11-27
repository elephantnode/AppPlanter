import Foundation
import AppKit

enum EditorOpener {
    static func open(app: DevApp, in editor: EditorApp, onError: (@MainActor (String) -> Void)? = nil) {
        let folderURL = URL(fileURLWithPath: app.workingDirectory)

        guard FileManager.default.fileExists(atPath: folderURL.path) else {
            onError?(String(format: String(localized: "The working directory could not be found.\n%@"), app.workingDirectory))
            return
        }

        // コマンドだけのエディタは前面に出すアプリが無いので、スクリプトを走らせるだけ。
        if editor.isCommandOnly {
            guard let script = editor.effectiveOpenScript else {
                onError?(String(localized: "No command is set for this editor."))
                return
            }
            runOpenScript(script, folder: folderURL, applicationURL: nil, onError: onError)
            return
        }

        let applicationURL = URL(fileURLWithPath: editor.appPath)

        guard FileManager.default.fileExists(atPath: applicationURL.path) else {
            onError?(String(format: String(localized: "The editor app could not be found.\n%@"), editor.appPath))
            return
        }

        if let script = editor.effectiveOpenScript {
            runOpenScript(script, folder: folderURL, applicationURL: applicationURL, onError: onError)
        } else {
            openFolder(folderURL, withApplicationAt: applicationURL, editorName: editor.name, onError: onError)
        }
    }

    private static func openFolder(
        _ folderURL: URL,
        withApplicationAt applicationURL: URL,
        editorName: String,
        onError: (@MainActor (String) -> Void)?
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true

        NSWorkspace.shared.open(
            [folderURL],
            withApplicationAt: applicationURL,
            configuration: configuration
        ) { _, error in
            if let error {
                print("Failed to open \(editorName): \(error.localizedDescription)")
                let message = error.localizedDescription
                Task { @MainActor in onError?(message) }
            }
        }
    }

    /// スクリプトで開いてから、アプリを前面に出す。
    /// CLI 経由だと表示は切り替わってもウィンドウが後ろのままになることがあるため。
    /// applicationURL が nil（コマンドだけのエディタ）なら `$2` は空文字で、前面化もしない。
    private static func runOpenScript(
        _ script: String,
        folder folderURL: URL,
        applicationURL: URL?,
        onError: (@MainActor (String) -> Void)?
    ) {
        let folder = folderURL.path
        let appPath = applicationURL?.path ?? ""

        Task {
            // どちらもサブプロセスの終了を同期的に待つのでメインスレッドから外す。
            // 環境は毎回取り直す。ログインシェルの PATH でないと CLI が見つからないし、
            // ProcessManager のキャッシュを共有するほど頻繁に呼ぶ処理でもない。
            let failure = await Task.detached {
                let environment = ProcessExecutionController.fetchShellEnvironment()
                return EditorOpenScript.run(
                    script: script,
                    folder: folder,
                    appPath: appPath,
                    environment: environment
                )
            }.value

            if let failure {
                onError?(failure)
                return
            }
            guard let applicationURL else { return }

            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: applicationURL, configuration: configuration) { _, error in
                if let error {
                    let message = error.localizedDescription
                    Task { @MainActor in onError?(message) }
                }
            }
        }
    }

    static func appIcon(for editor: EditorApp) -> NSImage? {
        guard !editor.isCommandOnly, FileManager.default.fileExists(atPath: editor.appPath) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: editor.appPath)
        image.size = NSSize(width: 18, height: 18)
        return image
    }

    static func acceptsFolders(_ editor: EditorApp) -> Bool {
        guard !editor.isCommandOnly else { return true }
        return EditorOpenScript.acceptsFolders(appAt: URL(fileURLWithPath: editor.appPath))
    }

    /// コマンドだけのエディタは確かめる .app が無いので、常に使える扱いにする。
    /// コマンドが見つからなければ、実行時のエラーで伝わる。
    static func isInstalled(_ editor: EditorApp) -> Bool {
        editor.isCommandOnly || FileManager.default.fileExists(atPath: editor.appPath)
    }
}
