#if DEBUG || DESIGN_SNAPSHOT
import SwiftUI

/// 本番と同じレイアウトとFormへ、メモリ内のBindingと無操作のクロージャを渡す。
/// ログイン項目、通知API、ログインシェル、CLI、設定バックアップを操作しない。
struct DesignSettingsPreview: View {
    @State private var selection: SettingsPane
    @State private var launchAtLogin = false
    @State private var showWindow = true
    @State private var language = AppLanguage.system
    @State private var notifyOnCrash = true
    @State private var notifyOnStart = false
    @State private var importMode: SettingsBackup.ImportMode
    let permissionDenied: Bool
    let checkingCLI: Bool
    let cliState: CLIInstaller.InstallState
    let cliOnPath: Bool
    let helperStatus: HostsHelperRegistration.Status
    var interactive = false

    private let directory = URL(fileURLWithPath: "/Preview/Command Line Tools/Development Workspace/bin")

    init(pane: SettingsPane = .general, permissionDenied: Bool = false, checkingCLI: Bool = false,
         cliState: CLIInstaller.InstallState = .notInstalled, cliOnPath: Bool = false,
         importMode: SettingsBackup.ImportMode = .merge, helperStatus: HostsHelperRegistration.Status = .enabled,
         interactive: Bool = false) {
        _selection = State(initialValue: pane)
        _importMode = State(initialValue: importMode)
        self.permissionDenied = permissionDenied
        self.checkingCLI = checkingCLI
        self.cliState = cliState
        self.cliOnPath = cliOnPath
        self.helperStatus = helperStatus
        self.interactive = interactive
    }

    var body: some View {
        SettingsPaneLayout(selection: $selection) {
            switch selection {
            case .general:
                GeneralSettingsForm(launchAtLogin: $launchAtLogin, showWindowAtLaunch: $showWindow, checkForUpdatesAutomatically: .constant(true),
                                    helperStatus: helperStatus, helperError: nil, onUninstall: {},
                                    language: { LanguageSettingsForm(selection: $language, needsRelaunch: language != .system, onRelaunch: {}) }, extra: { EmptyView() })
            case .notifications:
                NotificationsSettingsForm(notifyOnCrash: $notifyOnCrash, notifyOnStart: $notifyOnStart,
                                          isPermissionDenied: permissionDenied, onOpenSettings: {})
            case .commandLine:
                CLISettingsForm(state: cliState, isChecking: checkingCLI, destinationDirectory: directory,
                                searchPaths: cliOnPath ? [(cliState.installedURL?.deletingLastPathComponent() ?? directory).path] : [],
                                onInstall: { _ in }, onChooseFolder: {}, onRemove: { _ in }, onReveal: { _ in }, onCopy: { _ in })
            case .agents:
                AgentSettingsForm(accessEnabled: .constant(true), logAccessEnabled: .constant(false), operateEnabled: .constant(true), requestsEnabled: .constant(false), stopOnDisconnect: .constant(false),
                                  approvedClients: ["claude-code"], onRemoveClient: { _ in }, excludedApps: [], includedApps: [],
                                  onExclude: { _ in }, onInclude: { _ in }, isListening: true,
                                  listenFailure: nil, toolPath: "/Applications/AppPlanter.app/Contents/MacOS/appplanter-agent",
                                  activity: [], onCopy: { _ in })
            case .backup:
                BackupSettingsForm(importMode: $importMode, onExport: {}, onImport: {})
            }
        }
        .padding(Theme.Space.window)
        .background(CanvasBackground())
        .frame(width: Theme.Metrics.minimumWindowWidth - Theme.Metrics.railWidth, height: Theme.Metrics.minimumWindowHeight)
        .allowsHitTesting(interactive)
    }
}

#if DEBUG
#Preview("Settings · light · CLI") {
    DesignSettingsPreview(pane: .commandLine).preferredColorScheme(.light)
}
#Preview("Settings · notifications denied") {
    DesignSettingsPreview(pane: .notifications, permissionDenied: true).preferredColorScheme(.dark)
}
#Preview("Settings · replace") {
    DesignSettingsPreview(pane: .backup, importMode: .replace).preferredColorScheme(.dark)
}
#endif
#endif
