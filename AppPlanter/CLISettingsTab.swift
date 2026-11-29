import SwiftUI
import AppKit

/// `plant` コマンドのインストール UI。
///
/// 判定・コピーは `CLIInstaller` にあり、ここは状態表示と操作だけ。
struct CLISettingsTab: View {
    @State private var searchPaths: [String] = []
    @State private var state: CLIInstaller.InstallState = .notInstalled
    @State private var destinationDirectory = CLIInstaller.defaultDestinationDirectory
    @State private var isChecking = true
    @State private var alert: AppLaunchAlertInfo?

    var body: some View {
        CLISettingsForm(state: state, isChecking: isChecking, destinationDirectory: destinationDirectory, searchPaths: searchPaths,
                        onInstall: { install(into: $0) }, onChooseFolder: { chooseFolderAndInstall() },
                        onRemove: { uninstall(at: $0) },
                        onReveal: { NSWorkspace.shared.activateFileViewerSelecting([$0]) },
                        onCopy: { text in
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                        })
        .task { await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // ターミナルで .zshrc を直して戻ってきたときに反映する
            Task { await refresh() }
        }
        .alert(item: $alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
    }

    // MARK: - 操作

    /// ログインシェルの PATH を取り、その上に `plant` があるか調べる。
    ///
    /// GUI アプリの `ProcessInfo` の PATH は launchd のもので、ユーザーが
    /// ターミナルで見ている PATH とは別物。`.zshrc` を読んだ値でないと判定にならない。
    private func refresh() async {
        isChecking = true
        defer { isChecking = false }

        // fetchShellEnvironment はサブプロセスの終了を同期的に待つのでメインスレッドから外す。
        let environment = await Task.detached { ProcessExecutionController.fetchShellEnvironment() }.value
        searchPaths = CLIInstaller.searchPaths(fromPathVariable: environment["PATH"])
        state = CLIInstaller.state(
            searchPaths: searchPaths,
            bundledScript: CLIInstaller.bundledScriptURL()
        )
    }

    private func install(into directory: URL) {
        do {
            let installed = try CLIInstaller.install(
                bundledScript: CLIInstaller.bundledScriptURL(),
                into: directory
            )
            // PATH に無い場所へ入れた場合も「入っている」と見せたいので、探索結果ではなくこの実体を使う。
            state = .upToDate(installed)
            destinationDirectory = directory
            Task { await refresh() }
        } catch {
            alert = AppLaunchAlertInfo(
                title: String(localized: "Could not install the command"),
                message: error.localizedDescription
            )
        }
    }

    private func uninstall(at url: URL) {
        do {
            try CLIInstaller.uninstall(at: url)
            state = .notInstalled
            Task { await refresh() }
        } catch {
            alert = AppLaunchAlertInfo(
                title: String(localized: "Could not remove the command"),
                message: error.localizedDescription
            )
        }
    }

    private func chooseFolderAndInstall() {
        if let url = OpenPanel.chooseFolder(
            message: String(localized: "Choose a folder on your PATH to install the command into"),
            startingAt: destinationDirectory
        ) {
            install(into: url)
        }
    }
}

/// 表示とローカルな入力だけを扱う。PreviewではOSやシェルへ到達しない。
struct CLISettingsForm: View {
    let state: CLIInstaller.InstallState
    let isChecking: Bool
    let destinationDirectory: URL
    let searchPaths: [String]
    let onInstall: (URL) -> Void
    let onChooseFolder: () -> Void
    let onRemove: (URL) -> Void
    let onReveal: (URL) -> Void
    let onCopy: (String) -> Void

    /// 設置先が PATH に入っていないと、コピーしてもコマンド名で呼べない。
    private var needsPathHint: Bool {
        guard let installed = state.installedURL else {
            return !CLIInstaller.isOnSearchPath(destinationDirectory, searchPaths: searchPaths)
        }
        return !CLIInstaller.isOnSearchPath(installed.deletingLastPathComponent(), searchPaths: searchPaths)
    }

    private var pathHintDirectory: URL {
        state.installedURL?.deletingLastPathComponent() ?? destinationDirectory
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("The `plant` command registers the directory you are working in, without picking it in a file dialog.")
                        .fixedSize(horizontal: false, vertical: true)

                    SettingsCodeBlock(text: "cd ~/projects/my-site\nplant add --cmd \"npm run dev\"")

                    Text("AppPlanter opens the Review App Request form filled in with those values. Nothing is registered until you click Add.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Options") {
                // plant.sh の usage と同じ内容。オプションを変えたら plant.sh・ヘルプと揃えて直す。
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Theme.Space.md, verticalSpacing: Theme.Space.sm) {
                    ForEach(Self.options, id: \.flag) { option in
                        GridRow {
                            Text(verbatim: option.flag)
                                .font(Theme.Typography.code)
                                .textSelection(.enabled)
                            Text(option.summary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            Section {
                statusRow

                HStack {
                    switch state {
                    case .notInstalled:
                        Button("Install") { onInstall(destinationDirectory) }
                            .disabled(isChecking)
                        Button("Choose Folder…") { onChooseFolder() }
                            .disabled(isChecking)
                    case .outdated(let url):
                        Button("Update") { onInstall(url.deletingLastPathComponent()) }
                        Button("Remove") { onRemove(url) }
                    case .upToDate(let url):
                        Button("Show in Finder") { onReveal(url) }
                        Button("Remove") { onRemove(url) }
                    }

                    Spacer()
                }
            } footer: {
                Text("The script is copied out of AppPlanter.app, so it keeps working while the app is closed. Reinstall it after updating AppPlanter.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !isChecking && needsPathHint {
                Section {
                    HStack(alignment: .top, spacing: Theme.Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warning)

                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            Text(String(
                                format: String(localized: "%@ is not on your PATH, so the command cannot be run by name yet."),
                                pathHintDirectory.path
                            ))
                            .fixedSize(horizontal: false, vertical: true)

                            Text("Add this line to your `.zshrc`, then open a new Terminal window:")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Theme.mute)

                            SettingsCodeBlock(text: CLIInstaller.pathExportLine(for: pathHintDirectory))
                            Button("Copy") { onCopy(CLIInstaller.pathExportLine(for: pathHintDirectory)) }
                        }
                    }
                }
            }
        }
        .modifier(SettingsFormStyle())
    }

    /// 説明文はヘルプの「Options」（`CommandLineHelp`）と同じキーを使い、訳を共有する。
    private static let options: [(flag: String, summary: LocalizedStringKey)] = [
        ("--name NAME", "App name. Defaults to the name of the directory."),
        ("--dir PATH", "Working directory. Defaults to the current directory."),
        ("--cmd CMD", "Shell command to run. If omitted, AppPlanter guesses one from the files in the directory."),
        ("--url URL", "Local URL. Only `http://` and `https://` are accepted."),
        ("--group NAME", "Name of an existing group to put the app in."),
        ("--no-menu", "Register the app without showing it in the menu bar."),
    ]

    @ViewBuilder
    private var statusRow: some View {
        HStack(spacing: Theme.Space.sm) {
            if isChecking {
                ProgressView().controlSize(.small).frame(width: 16, height: 16)
                Text("Checking…")
                    .foregroundStyle(Theme.mute)
            } else {
                switch state {
                case .notInstalled:
                    Image(systemName: "circle.dashed").foregroundStyle(Theme.mute)
                    Text("Not installed")
                case .upToDate(let url):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("Installed")
                        Text(url.path)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.mute)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .help(url.path)
                            .textSelection(.enabled)
                    }
                case .outdated(let url):
                    Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(Theme.warning)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("An older version is installed")
                        Text(url.path)
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.mute)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .help(url.path)
                            .textSelection(.enabled)
                    }
                }
            }

            Spacer()
        }
    }

}
