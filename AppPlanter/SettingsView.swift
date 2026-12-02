import SwiftUI
import AppKit
import UserNotifications
import ServiceManagement

/// 設定の区分。メイン画面の設定タブの左カラムに並べる。
enum SettingsPane: Hashable, CaseIterable {
    case general, notifications, commandLine, agents, backup

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .notifications: String(localized: "Notifications")
        case .commandLine: String(localized: "Command Line")
        case .agents: String(localized: "AI Agents")
        case .backup: String(localized: "Backup")
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .notifications: "bell"
        case .commandLine: "chevron.left.forwardslash.chevron.right"
        case .agents: "sparkles"
        case .backup: "externaldrive"
        }
    }
}

struct SettingsTabView: View {
    @Binding var selection: SettingsPane

    var body: some View {
        SettingsPaneLayout(selection: $selection) {
            switch selection {
            case .general: GeneralSettingsTab()
            case .notifications: NotificationsSettingsTab()
            case .commandLine: CLISettingsTab()
            case .agents: AgentSettingsTab()
            case .backup: BackupSettingsTab()
            }
        }
    }
}

/// 左カラムで区分を選び、右にその設定を出す。Previewにも同じレイアウトを使う。
struct SettingsPaneLayout<Content: View>: View {
    @Binding var selection: SettingsPane
    @ViewBuilder var content: Content

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)
            content
                // tint はトグルの塗り用の色で、標準のボタンでは文字色にもなってダークで読みにくい。
                .buttonStyle(SecondaryPillButtonStyle())
                .frame(maxWidth: Theme.Metrics.settingsContentWidth)
                .frame(minWidth: 460, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .tint(Theme.controlAccent)
    }

    private var sidebar: some View {
        List(selection: Binding(
            get: { Optional(selection) },
            set: { if let value = $0 { selection = value } }
        )) {
            // ほかのタブの左カラムと同じく見出し付きの節に入れて、行の文字サイズと色をそろえる。
            Section {
                ForEach(SettingsPane.allCases, id: \.self) { pane in
                    SidebarLabel(title: pane.title, systemImage: pane.systemImage, isSelected: selection == pane)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .tag(pane)
                        .sidebarRow(isSelected: selection == pane)
                }
            } header: {
                SidebarSectionTitle(title: "Settings")
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .sidebarPanel()
    }
}

// MARK: - General

private struct GeneralSettingsTab: View {
    @EnvironmentObject var store: SettingsStore
    @EnvironmentObject var quickSwitcher: QuickSwitcherController
    @EnvironmentObject var helperManager: HostsHelperManager
    @State private var isConfirmingUninstall = false

    var body: some View {
        GeneralSettingsForm(
            launchAtLogin: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }),
            launchAtLoginNeedsApproval: store.launchAtLoginState == .needsApproval,
            onOpenLoginItems: { SMAppService.openSystemSettingsLoginItems() },
            showWindowAtLaunch: $store.showWindowAtLaunch,
            checkForUpdatesAutomatically: $store.checkForUpdatesAutomatically,
            helperStatus: helperManager.status, helperError: helperManager.lastErrorMessage,
            onUninstall: { isConfirmingUninstall = true },
            language: { LanguageSettingsSection() },
            extra: {
                QuickSwitcherSettingsSection(controller: quickSwitcher)
                HTTPSSettingsSection()
                UndoChangesSection()
            }
        )
        .onAppear {
            helperManager.refresh()
            store.refreshLaunchAtLogin()
        }
        // システム設定で許可して戻ってきたら、すぐに反映する。
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshLaunchAtLogin()
        }
        .confirmationDialog("Uninstall the hosts helper?", isPresented: $isConfirmingUninstall, titleVisibility: .visible) {
            Button("Uninstall", role: .destructive) { Task { await helperManager.uninstall() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("AppPlanter will no longer be able to change /etc/hosts. Entries already written stay in /etc/hosts, so use Turn All Off first if you want them removed.")
        }
    }
}

struct GeneralSettingsForm<Language: View, Extra: View>: View {
    @Binding var launchAtLogin: Bool
    /// 登録したが、システム設定の「バックグラウンドでの実行を許可」で OFF になっている。
    var launchAtLoginNeedsApproval: Bool = false
    var onOpenLoginItems: () -> Void = {}
    @Binding var showWindowAtLaunch: Bool
    @Binding var checkForUpdatesAutomatically: Bool
    let helperStatus: HostsHelperRegistration.Status
    let helperError: String?
    let onUninstall: () -> Void
    @ViewBuilder var language: Language
    /// ストアを必要とする欄。Preview では空にする。
    @ViewBuilder var extra: Extra

    var body: some View {
        Form {
            language
            Section {
                Toggle(isOn: $launchAtLogin) {
                    SettingsToggleLabel(title: "Launch at Login", detail: "Automatically start AppPlanter when you log in to your Mac.")
                }
                .accessibilityLabel("Launch at Login")
                .accessibilityHint("Automatically start AppPlanter when you log in to your Mac.")
                if launchAtLogin && launchAtLoginNeedsApproval {
                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Label("macOS needs your approval", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warning)
                        Text("AppPlanter will not open at login until you turn it on under Allow in the Background in System Settings > General > Login Items & Extensions.")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.mute)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open System Settings") { onOpenLoginItems() }
                    }
                }
                Toggle(isOn: $showWindowAtLaunch) {
                    SettingsToggleLabel(title: "Show main window at launch", detail: "Open the main window automatically when AppPlanter starts.")
                }
                .accessibilityLabel("Show main window at launch")
                .accessibilityHint("Open the main window automatically when AppPlanter starts.")
                Toggle(isOn: $checkForUpdatesAutomatically) {
                    SettingsToggleLabel(title: "Check for updates automatically", detail: "Once a day, AppPlanter asks GitHub for the latest release and tells you in the menu bar when there is a new version. Nothing is downloaded or installed automatically.")
                }
                .accessibilityLabel("Check for updates automatically")
                .accessibilityHint("Once a day, AppPlanter asks GitHub for the latest release and tells you in the menu bar when there is a new version. Nothing is downloaded or installed automatically.")
            }
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text(helperStatusText)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                    if let helperError {
                        Label(helperError, systemImage: "exclamationmark.triangle")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(Theme.danger)
                    }
                    if helperStatus == .enabled || helperStatus == .requiresApproval {
                        Button("Uninstall Helper…") { onUninstall() }
                    }
                }
            } header: {
                Text("Hosts Helper")
            }
            extra
        }
        .modifier(SettingsFormStyle())
    }

    private var helperStatusText: String {
        switch helperStatus {
        case .enabled: String(localized: "Installed. Uninstall it only if you no longer use the Hosts tab.")
        case .requiresApproval: String(localized: "Waiting for approval in System Settings.")
        case .notRegistered: String(localized: "Not installed. Install it from the Hosts tab when you need it.")
        case .notFound: String(localized: "This copy of AppPlanter does not contain the hosts helper.")
        }
    }
}

// MARK: - Notifications

private struct NotificationsSettingsTab: View {
    @EnvironmentObject var store: SettingsStore
    @State private var isPermissionDenied = false

    var body: some View {
        NotificationsSettingsForm(notifyOnCrash: $store.notifyOnCrash, notifyOnStart: $store.notifyOnStart,
                                  isPermissionDenied: isPermissionDenied,
                                  onOpenSettings: { AppNotificationService.openSystemNotificationSettings() })
        .task { await refreshPermissionState() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshPermissionState() }
        }
    }

    private func refreshPermissionState() async {
        isPermissionDenied = await AppNotificationService.authorizationStatus() == .denied
    }
}

struct NotificationsSettingsForm: View {
    @Binding var notifyOnCrash: Bool
    @Binding var notifyOnStart: Bool
    let isPermissionDenied: Bool
    let onOpenSettings: () -> Void

    var body: some View {
        Form {
            if isPermissionDenied {
                Section {
                    HStack(alignment: .top, spacing: Theme.Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.warning).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            Text("Notifications are turned off for AppPlanter.")
                            Text("The settings below have no effect until you allow notifications in System Settings.")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Theme.mute)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Open System Settings") { onOpenSettings() }
                        }
                    }
                }
            }
            Section {
                Toggle(isOn: $notifyOnCrash) {
                    SettingsToggleLabel(title: "Notify when a process crashes", detail: "Show a notification when an app exits with a non-zero status code.")
                }
                .accessibilityLabel("Notify when a process crashes")
                .accessibilityHint("Show a notification when an app exits with a non-zero status code.")
                Toggle(isOn: $notifyOnStart) {
                    SettingsToggleLabel(title: "Notify when a process starts", detail: "Show a notification each time you start an app.")
                }
                .accessibilityLabel("Notify when a process starts")
                .accessibilityHint("Show a notification each time you start an app.")
            } footer: {
                Text("Notifications require permission in System Settings > Notifications > AppPlanter.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .modifier(SettingsFormStyle())
    }
}

#if DEBUG
#Preview("Settings · Midnight Slate") {
    DesignSettingsPreview().preferredColorScheme(.dark)
}
#endif
