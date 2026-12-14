import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 設定のエクスポート／インポート画面。
///
/// 判断のいる処理は `SettingsBackup` 側に置き、ここはファイル選択と
/// ストアへの反映、そして確認だけを受け持つ。
struct BackupSettingsTab: View {
    @EnvironmentObject var quickSwitcher: QuickSwitcherController
    @EnvironmentObject var settingsStore: SettingsStore
    @EnvironmentObject var languageStore: AppLanguageStore
    @EnvironmentObject var appStore: AppRegistryStore
    @EnvironmentObject var groupStore: GroupRegistryStore
    @EnvironmentObject var editorStore: EditorRegistryStore
    @EnvironmentObject var processManager: ProcessManager
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var httpsStore: HTTPSStore

    @State private var importMode: SettingsBackup.ImportMode = .merge
    @State private var pendingImport: PendingImport?
    @State private var notice: AppLaunchAlertInfo?

    /// 確認待ちのインポート。適用結果を先に計算しておき、確認文面と実際に
    /// 書き込む内容が食い違わないようにする。
    private struct PendingImport {
        let outcome: SettingsBackup.ImportOutcome
        let mode: SettingsBackup.ImportMode
        /// 新しく入るコマンドのうち、注意のあるもの（`ImportCommandReview`）。
        let commandReview: [ImportCommandReview.Item]
    }

    var body: some View {
        BackupSettingsForm(importMode: $importMode, onExport: { exportSettings() }, onImport: { chooseFileToImport() })
        .confirmationDialog(
            "Import these settings?",
            isPresented: $pendingImport.isPresent(),
            titleVisibility: .visible
        ) {
            if let pending = pendingImport {
                Button("Import", role: pending.mode == .replace ? .destructive : nil) {
                    applyImport(pending)
                    pendingImport = nil
                }
                // 注意のあるコマンドが入るときは、Return でそのまま取り込まないよう「キャンセル」を既定にする。
                Button("Cancel", role: .cancel) { pendingImport = nil }
                    .keyboardShortcut(pending.commandReview.isEmpty ? nil : .defaultAction)
            }
        } message: {
            if let pending = pendingImport {
                Text(confirmationMessage(for: pending))
            }
        }
        .alert(
            Text(notice?.title ?? ""),
            isPresented: $notice.isPresent()
        ) {
            Button("OK") { notice = nil }
        } message: {
            Text(notice?.message ?? "")
        }
    }

    // MARK: - Export

    private func exportSettings() {
        quickSwitcher.cancel()
        let archive = currentArchive()

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = SettingsBackup.fileName(at: Date())
        panel.canCreateDirectories = true
        panel.title = String(localized: "Export Settings")

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try SettingsBackup.encode(archive)
            try data.write(to: url, options: .atomic)
            notice = AppLaunchAlertInfo(
                title: String(localized: "Export Complete"),
                message: String(format: String(localized: "Settings were exported to:\n%@"), url.path)
            )
        } catch {
            notice = AppLaunchAlertInfo(
                title: String(localized: "Could not export settings"),
                message: error.localizedDescription
            )
        }
    }

    // MARK: - Import

    private func chooseFileToImport() {
        quickSwitcher.cancel()
        guard let url = OpenPanel.chooseFile(of: [.json], title: String(localized: "Import Settings")) else { return }

        do {
            let archive = try SettingsBackup.decode(try Data(contentsOf: url))
            let current = currentSettings()
            let outcome = SettingsBackup.apply(archive, to: current, mode: importMode)
            pendingImport = PendingImport(outcome: outcome, mode: importMode,
                                          commandReview: ImportCommandReview.items(in: outcome, current: current))
        } catch {
            notice = AppLaunchAlertInfo(
                title: String(localized: "Could not import settings"),
                message: error.localizedDescription
            )
        }
    }

    private func currentArchive() -> SettingsArchive {
        SettingsBackup.currentArchive(
            apps: appStore, groups: groupStore, editors: editorStore, settings: settingsStore,
            https: httpsStore, quickSwitcher: quickSwitcher, language: languageStore, hosts: hostsStore
        )
    }

    private func currentSettings() -> SettingsBackup.CurrentSettings {
        SettingsBackup.CurrentSettings(
            apps: appStore.apps,
            groups: groupStore.groups,
            editors: editorStore.editors,
            preferredTerminal: editorStore.preferredTerminal,
            hosts: hostsStore.configuration
        )
    }

    private func confirmationMessage(for pending: PendingImport) -> String {
        let summary = pending.outcome.summary
        var lines: [String] = []

        switch pending.mode {
        case .merge:
            lines.append(String(
                format: String(localized: "%lld apps, %lld groups, and %lld editors will be added."),
                Int64(summary.addedApps), Int64(summary.addedGroups), Int64(summary.addedEditors)
            ))
            if summary.skippedTotal > 0 {
                lines.append(String(
                    format: String(localized: "%lld entries are already registered and will be skipped."),
                    Int64(summary.skippedTotal)
                ))
            }
        case .replace:
            lines.append(String(
                format: String(localized: "Your current settings will be replaced with %lld apps, %lld groups, and %lld editors."),
                Int64(pending.outcome.apps.count), Int64(pending.outcome.groups.count), Int64(pending.outcome.editors.count)
            ))
        }

        // hosts は取り込んでも反映しない。ON にしていた項目が OFF で届くことを先に伝える。
        if summary.addedHostsItems > 0 {
            lines.append(String(
                format: String(localized: "%lld hosts items will be added. They are imported turned off, and /etc/hosts is not changed until you turn them on."),
                Int64(summary.addedHostsItems)
            ))
        }
        if let line = restorableHostsLine(for: pending) { lines.append(line) }

        // 新しく入るコマンドの注意。読み込みでは何も動かないが、開始したときにこの Mac で動く。
        if let text = ImportCommandReview.confirmationText(for: pending.commandReview) { lines.append(text) }

        // ログイン項目は macOS の設定なので、変わるときは先に伝える。
        if let launchAtLogin = pending.outcome.preferences?.launchAtLogin, launchAtLogin != settingsStore.launchAtLogin {
            lines.append(launchAtLogin
                ? String(localized: "Launch at Login will be turned on.")
                : String(localized: "Launch at Login will be turned off."))
        }

        // 置換で登録から外れたアプリのプロセスは走ったままになり、
        // AppPlanter から止められなくなる。先に伝えておく。
        let runningCount = processManager.runningAppNames().count
        if pending.mode == .replace && runningCount > 0 {
            lines.append(String(
                format: String(localized: "%lld apps are running. Any app that is no longer registered after the import keeps running and can no longer be stopped from AppPlanter."),
                Int64(runningCount)
            ))
        }

        return lines.joined(separator: "\n\n")
    }

    private func applyImport(_ pending: PendingImport) {
        quickSwitcher.cancel()
        // 適用前の設定をディスクへ残す。インポートを取り消す唯一の手段になる。
        let backupURL = backUpCurrentSettings()

        let outcome = pending.outcome
        // グループを先に保存する。2 つの独立した didSet 保存なので、間で落ちたときに
        // 「空のグループ」で済むほうが「書かれていないグループを指すアプリ」よりよい。
        groupStore.groups = outcome.groups
        appStore.apps = outcome.apps
        editorStore.editors = outcome.editors
        editorStore.preferredTerminal = outcome.preferredTerminal
        // アプリより後に置く。取り込み結果はすでに存在するアプリだけを指している。
        hostsStore.replaceConfigurationWithoutApplying(outcome.hosts)

        if let preferences = outcome.preferences {
            settingsStore.showWindowAtLaunch = preferences.showWindowAtLaunch
            settingsStore.notifyOnCrash = preferences.notifyOnCrash
            settingsStore.notifyOnStart = preferences.notifyOnStart
            if let check = preferences.checkForUpdatesAutomatically { settingsStore.checkForUpdatesAutomatically = check }
            quickSwitcher.applyImportedPreferences(preferences)
            if let language = preferences.language { languageStore.select(language) }
            if let port = preferences.httpsPort.flatMap(UInt16.init(exactly:)) { httpsStore.setPort(port) }
            if let launchAtLogin = preferences.launchAtLogin, launchAtLogin != settingsStore.launchAtLogin {
                settingsStore.setLaunchAtLogin(launchAtLogin)
            }
        }

        notice = AppLaunchAlertInfo(
            title: String(localized: "Import Complete"),
            message: completionMessage(for: pending, backupURL: backupURL)
        )
    }

    private func completionMessage(for pending: PendingImport, backupURL: URL?) -> String {
        let summary = pending.outcome.summary
        var lines: [String] = []

        switch pending.mode {
        case .merge:
            lines.append(String(
                format: String(localized: "Added %lld apps, %lld groups, and %lld editors."),
                Int64(summary.addedApps), Int64(summary.addedGroups), Int64(summary.addedEditors)
            ))
        case .replace:
            lines.append(String(
                format: String(localized: "Replaced your settings with %lld apps, %lld groups, and %lld editors."),
                Int64(pending.outcome.apps.count), Int64(pending.outcome.groups.count), Int64(pending.outcome.editors.count)
            ))
        }

        if summary.removedGroupMembers > 0 {
            lines.append(String(
                format: String(localized: "%lld apps referred to a group that is not registered and were moved to Ungrouped."),
                Int64(summary.removedGroupMembers)
            ))
        }

        if let line = restorableHostsLine(for: pending) { lines.append(line) }

        if let launchAtLogin = pending.outcome.preferences?.launchAtLogin {
            if settingsStore.launchAtLogin != launchAtLogin {
                lines.append(String(localized: "Launch at Login could not be changed. Change it in Settings > General."))
            }
        }

        if let backupURL {
            lines.append(String(
                format: String(localized: "A copy of your previous settings was saved to:\n%@"),
                backupURL.path
            ))
        }

        if pending.outcome.preferences != nil, let warning = quickSwitcher.registrationNotice {
            lines.append(warning)
        }
        if pending.outcome.preferences?.language != nil, languageStore.needsRelaunch {
            lines.append(String(localized: "The language changes after you relaunch AppPlanter."))
        }
        return lines.joined(separator: "\n\n")
    }

    /// ファイルで ON だった Hosts の項目を、取り込み後に「前回の状態に戻す」で戻せるか。
    ///
    /// 取り込み先で ON の項目があるとボタンが出ないので、そのときは案内しない。
    private func restorableHostsLine(for pending: PendingImport) -> String? {
        let count = pending.outcome.summary.restorableHostsItems
        guard count > 0, pending.outcome.hosts.canRestoreLastEnabled else { return nil }
        return String(
            format: String(localized: "%lld hosts items were on in the file. Use Turn On Previous in the Hosts tab to turn them on again."),
            Int64(count)
        )
    }

    private func backUpCurrentSettings() -> URL? {
        let archive = currentArchive()

        guard let data = try? SettingsBackup.encode(archive) else { return nil }
        return RegistryPersistence.write(
            data,
            fileName: RegistryPersistence.preImportBackupFileName(at: Date()),
            describedAs: "settings before import"
        )
    }
}

extension SettingsBackup {
    /// 今の設定をまるごとアーカイブにする。書き出し、インポート前の退避、「元に戻す」前の退避で同じものを使う。
    @MainActor
    static func currentArchive(
        apps: AppRegistryStore, groups: GroupRegistryStore, editors: EditorRegistryStore, settings: SettingsStore,
        https: HTTPSStore, quickSwitcher: QuickSwitcherController, language: AppLanguageStore, hosts: HostsStore
    ) -> SettingsArchive {
        makeArchive(
            apps: apps.apps,
            groups: groups.groups,
            editors: editors.editors,
            preferredTerminal: editors.preferredTerminal,
            preferences: SettingsArchive.Preferences(
                showWindowAtLaunch: settings.showWindowAtLaunch,
                notifyOnCrash: settings.notifyOnCrash,
                notifyOnStart: settings.notifyOnStart,
                httpsPort: Int(https.port),
                quickSwitcher: quickSwitcher.settings.configuration,
                language: language.selection,
                launchAtLogin: settings.launchAtLogin,
                checkForUpdatesAutomatically: settings.checkForUpdatesAutomatically
            ),
            hosts: hosts.configuration,
            appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        )
    }
}

struct BackupSettingsForm: View {
    @Binding var importMode: SettingsBackup.ImportMode
    let onExport: () -> Void
    let onImport: () -> Void

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("Export your registered apps, groups, editors, and general settings to a single JSON file.")
                    Text("Terms of use acceptance is never included in a backup.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.mute)

                    Button("Export…") { onExport() }
                }
            } header: {
                Text("Back Up Settings")
            }

            Section {
                Picker(selection: $importMode) {
                    Text("Merge").tag(SettingsBackup.ImportMode.merge)
                    Text("Replace").tag(SettingsBackup.ImportMode.replace)
                } label: {
                    Text("Import Mode")
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text(importModeDescription)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)

                    Button("Import…") { onImport() }
                }
            } header: {
                Text("Restore Settings")
            } footer: {
                Text("Before an import is applied, a copy of your current settings is saved to ~/.appplanter/backups.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(SettingsFormStyle())
    }

    private var importModeDescription: String {
        switch importMode {
        case .merge:
            return String(localized: "Add entries that are not registered yet. Existing entries and general settings are left as they are.")
        case .replace:
            return String(localized: "Discard the current settings and use the contents of the file, including general settings.")
        }
    }

}
