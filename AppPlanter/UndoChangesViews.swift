import SwiftUI
import AppKit

/// 設定 > 一般 の「AppPlanter が加えた変更をすべて元に戻す」欄。
struct UndoChangesSection: View {
    @State private var isPresented = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                Text("Removes what AppPlanter added to this Mac outside its own settings: the hosts entries, the local certificate, the hosts helper, Launch at Login, and the plant command. Do this before you delete AppPlanter.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Undo All Changes…") { isPresented = true }
            }
        } header: {
            Text("Undo Changes")
        }
        .sheet(isPresented: $isPresented) { UndoChangesSheet() }
    }
}

/// 手順の確認、実行、結果を 1 枚のシートで見せる。
///
/// 何をするかは `UninstallPlan` が決める。ここは状態を集めて、決まった手順をストアに渡すだけ。
struct UndoChangesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appStore: AppRegistryStore
    @EnvironmentObject var groupStore: GroupRegistryStore
    @EnvironmentObject var editorStore: EditorRegistryStore
    @EnvironmentObject var settingsStore: SettingsStore
    @EnvironmentObject var httpsStore: HTTPSStore
    @EnvironmentObject var quickSwitcher: QuickSwitcherController
    @EnvironmentObject var languageStore: AppLanguageStore
    @EnvironmentObject var hostsStore: HostsStore
    @EnvironmentObject var helperManager: HostsHelperManager

    private enum Phase {
        case checking
        case review(UninstallPlan.State)
        case running
        case finished(Outcome, remaining: UninstallPlan.State)
    }

    private struct Outcome {
        var backupURL: URL?
        var completed: [UninstallPlan.Step] = []
        var failure: (step: UninstallPlan.Step, message: String)?
    }

    @State private var phase = Phase.checking

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            Text("Undo AppPlanter's Changes")
                .font(.title2).fontWeight(.semibold)

            switch phase {
            case .checking:
                progress("Checking what AppPlanter has changed…")
            case .review(let state):
                review(state)
            case .running:
                progress("Undoing changes…")
            case .finished(let outcome, let remaining):
                finished(outcome, remaining: remaining)
            }
        }
        .padding(Theme.Space.window)
        .frame(width: 520)
        .interactiveDismissDisabled(isRunning)
        .task { phase = .review(await currentState()) }
    }

    private var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    // MARK: - 画面

    private func progress(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: Theme.Space.sm) {
            ProgressView().controlSize(.small)
            Text(title)
        }
    }

    @ViewBuilder
    private func review(_ state: UninstallPlan.State) -> some View {
        let steps = UninstallPlan.steps(for: state)
        let blocker = UninstallPlan.blocker(for: state)

        if steps.isEmpty {
            Text("AppPlanter has nothing left to undo on this Mac.")
        } else {
            Text("AppPlanter will do the following, in this order. The backup comes first, so you can import it later to set everything up again.")
                .fixedSize(horizontal: false, vertical: true)
            stepList(steps, systemImage: "circle", color: Theme.mute)
        }
        if let foreign = state.foreignPlant { foreignPlantNote(foreign) }
        if let blocker { blockerView(blocker) }
        keptNote

        HStack {
            Spacer()
            if steps.isEmpty {
                Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
            } else {
                Button("Cancel", role: .cancel) { dismiss() }
                // 取り消せない操作なので、Return では実行しない。
                Button("Undo Changes", role: .destructive) { run(steps) }
                    .disabled(blocker != nil)
            }
        }
    }

    @ViewBuilder
    private func finished(_ outcome: Outcome, remaining: UninstallPlan.State) -> some View {
        let left = UninstallPlan.steps(for: remaining).filter { $0 != .backUpSettings }

        if outcome.failure == nil && left.isEmpty {
            Label("Everything AppPlanter changed on this Mac has been undone.", systemImage: "checkmark.circle")
                .foregroundStyle(Theme.success)
        }
        if !outcome.completed.isEmpty {
            stepList(outcome.completed, systemImage: "checkmark.circle.fill", color: Theme.success)
        }
        if let failure = outcome.failure {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Label(Self.title(of: failure.step), systemImage: "xmark.octagon.fill")
                    .foregroundStyle(Theme.danger)
                Text(failure.message)
                    .font(Theme.Typography.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Text("AppPlanter stopped here. The steps after it were not run.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
            }
        }
        if !left.isEmpty {
            Text("Still on this Mac:")
                .fontWeight(.semibold)
            stepList(left, systemImage: "exclamationmark.circle", color: Theme.warning)
        }
        if let blocker = UninstallPlan.blocker(for: remaining) { blockerView(blocker) }
        if let backupURL = outcome.backupURL {
            Text(String(format: String(localized: "A copy of your previous settings was saved to:\n%@"), backupURL.path))
                .font(Theme.Typography.caption)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        keptNote

        HStack {
            Spacer()
            Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }

    private func stepList(_ steps: [UninstallPlan.Step], systemImage: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            ForEach(steps, id: \.self) { step in
                Label {
                    Text(Self.title(of: step)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: systemImage).foregroundStyle(color)
                }
            }
        }
    }

    private func foreignPlantNote(_ url: URL) -> some View {
        Text(String(format: String(localized: "The plant command at %@ was not installed by AppPlanter, so it is left alone."), url.path))
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.mute)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func blockerView(_ blocker: UninstallPlan.Blocker) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            Label(Self.message(of: blocker), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if blocker == .helperNeeded(.requiresApproval) {
                    Button("Open System Settings") { HostsHelperRegistration.openSystemSettings() }
                }
                if blocker == .helperNeedsUpdate {
                    Button("Update Helper") {
                        Task {
                            await helperManager.update()
                            recheck()
                        }
                    }
                }
                Button("Check Again") { recheck() }
            }
        }
    }

    /// 消さないものと、その場所。アプリを消した後に自分で消せるよう、コマンドを示す。
    private var keptNote: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text("Your registered apps and settings stay in AppPlanter, and its logs and backups stay in ~/.appplanter. To remove them after deleting AppPlanter, run these in Terminal:")
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "rm -rf ~/.appplanter\ndefaults delete \(HostsHelperConstants.appBundleIdentifier)")
                .font(Theme.Typography.code)
                .textSelection(.enabled)
        }
        .font(Theme.Typography.caption)
        .foregroundStyle(Theme.mute)
    }

    // MARK: - 文言

    static func title(of step: UninstallPlan.Step) -> String {
        switch step {
        case .backUpSettings:
            String(localized: "Save a backup of your settings to ~/.appplanter/backups")
        case .turnOffHosts:
            String(localized: "Turn off every hosts entry and remove AppPlanter's section from /etc/hosts")
        case .removeCertificate:
            String(localized: "Remove the local HTTPS certificate, its key, and its trust setting")
        case .unregisterHelper:
            String(localized: "Uninstall the hosts helper")
        case .turnOffLaunchAtLogin:
            String(localized: "Turn off Launch at Login")
        case .removePlant(let url):
            String(format: String(localized: "Remove the plant command at %@"), url.path)
        }
    }

    static func message(of blocker: UninstallPlan.Blocker) -> String {
        switch blocker {
        case .helperNeeded(.requiresApproval):
            String(localized: "AppPlanter's section is still in /etc/hosts, and the hosts helper that removes it is waiting for approval. Approve it in System Settings, then check again.")
        case .helperNeeded:
            String(localized: "AppPlanter's section is still in /etc/hosts, but the hosts helper that removes it is not installed. Install it from the Hosts tab, then check again.")
        case .helperNeedsUpdate:
            String(localized: "AppPlanter's section is still in /etc/hosts, and the hosts helper that removes it needs to be updated first.")
        case .brokenHostsFile(let reason):
            reason.message + "\n\n" + String(localized: "Fix or remove the AppPlanter lines in /etc/hosts by hand, then reload.")
        case .unreadableHostsFile:
            String(localized: "/etc/hosts could not be read.")
        }
    }

    // MARK: - 状態と実行

    private func recheck() {
        phase = .checking
        Task { phase = .review(await currentState()) }
    }

    /// 今の状態を集める。`plant` の場所はログインシェルの PATH で探すので、メインスレッドから外す。
    private func currentState() async -> UninstallPlan.State {
        hostsStore.refresh()
        await helperManager.refreshAndCheck()
        await httpsStore.loadStatus()

        let bundled = CLIInstaller.bundledScriptURL()
        let plant = await Task.detached { () -> (ours: URL?, foreign: URL?) in
            let environment = ProcessExecutionController.fetchShellEnvironment()
            let paths = CLIInstaller.searchPaths(fromPathVariable: environment["PATH"])
            guard let url = CLIInstaller.installedCommandURL(searchPaths: paths) else { return (nil, nil) }
            return CLIInstaller.isAppPlanterScript(at: url, bundledScript: bundled) ? (url, nil) : (nil, url)
        }.value

        let hasCertificate: Bool = switch httpsStore.authorityStatus {
        case .ready, .untrusted, .expiring: true
        case .missing, nil: false
        }
        return UninstallPlan.State(
            hostsFile: UninstallPlan.hostsFile(fileText: hostsStore.fileText),
            hasEnabledHostsItems: !hostsStore.configuration.isAllOff,
            helper: helperManager.status,
            helperNeedsUpdate: helperManager.compatibility.needsUpdate,
            hasCertificate: hasCertificate,
            launchAtLogin: settingsStore.launchAtLogin,
            plant: plant.ours,
            foreignPlant: plant.foreign
        )
    }

    private func run(_ steps: [UninstallPlan.Step]) {
        quickSwitcher.cancel()
        phase = .running
        Task {
            var outcome = Outcome()
            for step in steps {
                if let message = await perform(step, outcome: &outcome) {
                    outcome.failure = (step, message)
                    break
                }
                outcome.completed.append(step)
            }
            phase = .finished(outcome, remaining: await currentState())
        }
    }

    /// 1 つの手順を行う。失敗したら理由を返す。
    private func perform(_ step: UninstallPlan.Step, outcome: inout Outcome) async -> String? {
        switch step {
        case .backUpSettings:
            let archive = SettingsBackup.currentArchive(
                apps: appStore, groups: groupStore, editors: editorStore, settings: settingsStore,
                https: httpsStore, quickSwitcher: quickSwitcher, language: languageStore, hosts: hostsStore
            )
            outcome.backupURL = (try? SettingsBackup.encode(archive)).flatMap {
                RegistryPersistence.write($0, fileName: RegistryPersistence.preUndoBackupFileName(at: Date()), describedAs: "settings before undo")
            }
            return outcome.backupURL == nil ? String(localized: "The backup could not be saved, so nothing was changed.") : nil
        case .turnOffHosts:
            guard await !hostsStore.disableAllAndRemoveBlock() else { return nil }
            let failure = hostsStore.lastFailure
            hostsStore.lastFailure = nil
            return failure?.message { $0.displayName(apps: appStore.apps, configuration: hostsStore.configuration) }
                ?? String(localized: "/etc/hosts could not be changed.")
        case .removeCertificate:
            return await httpsStore.removeAuthority()?.message
        case .unregisterHelper:
            await helperManager.uninstall()
            guard helperManager.status == .enabled || helperManager.status == .requiresApproval else { return nil }
            return helperManager.lastErrorMessage ?? String(localized: "The hosts helper could not be uninstalled.")
        case .turnOffLaunchAtLogin:
            settingsStore.setLaunchAtLogin(false)
            return settingsStore.launchAtLogin ? String(localized: "Launch at Login could not be changed. Change it in Settings > General.") : nil
        case .removePlant(let url):
            do {
                try CLIInstaller.uninstall(at: url)
                return nil
            } catch {
                return error.localizedDescription
            }
        }
    }
}
