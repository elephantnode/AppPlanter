import SwiftUI

struct TermsView: View {
    @EnvironmentObject var settingsStore: SettingsStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TermsPresentation(onDecline: { NSApp.terminate(nil) }, onAccept: {
            settingsStore.hasAcceptedTerms = true
            NSApp.activate(ignoringOtherApps: true)
            if settingsStore.showWindowAtLaunch { openWindow(id: "main") }
            closeTermsWindow()
        })
    }

    private func closeTermsWindow() {
        NSApp.windows.first { $0.identifier?.rawValue == "terms" }?.close()
    }
}

/// メイン画面の中身。規約に同意するまでは、どの経路で開かれても操作画面を出さない。
///
/// メニューやショートカットは規約の画面へ案内するが、macOS がウィンドウを復元したり、
/// 「ウィンドウ」メニューから開かれたりすることもあるので、画面の側でも止める。
struct MainWindowContent: View {
    @EnvironmentObject var settingsStore: SettingsStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if settingsStore.hasAcceptedTerms {
            ContentView()
        } else {
            TermsRequiredView { openWindow(id: "terms") }
                .onAppear { openWindow(id: "terms") }
        }
    }
}

struct TermsRequiredView: View {
    let onShowTerms: () -> Void

    var body: some View {
        VStack(spacing: Theme.Space.lg) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text("Please read and accept the terms of use to continue.")
                .foregroundStyle(Theme.ink)
            Button("Terms of Use…", action: onShowTerms)
                .buttonStyle(PrimaryPillButtonStyle())
        }
        .frame(minWidth: Theme.Metrics.minimumWindowWidth, maxWidth: .infinity,
               minHeight: Theme.Metrics.minimumWindowHeight, maxHeight: .infinity)
        .background(CanvasBackground())
    }
}

/// 利用規約の表示。Previewでは同意状態やアプリの終了へ到達しない。
struct TermsPresentation: View {
    let onDecline: () -> Void
    let onAccept: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)

                Text("Before You Start")
                    .font(.title2)
                    .fontWeight(.semibold)

                Text("Please read and accept the terms of use to continue.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 28)
            .padding(.horizontal, 28)
            .padding(.bottom, 20)

            Divider()

            // Terms body
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TermsSection(title: "Shell Command Execution") {
                        Text("AppPlanter executes the shell commands you register, using your login shell (zsh) with your full user environment. Each registered command runs with the same privileges as your user account — the same level of access as running the command in Terminal.")
                    }

                    TermsSection(title: "Your Responsibility") {
                        Text("You are solely responsible for the commands you register. AppPlanter performs basic safety checks but does not sandbox or restrict command behavior. Do not register commands that require elevated privileges or that could cause unintended system changes.")
                    }

                    TermsSection(title: "Process Control") {
                        Text("AppPlanter can start, stop, and force-terminate processes, and can kill any process visible in the Ports tab by PID. Use these features with care.")
                    }

                    TermsSection(title: "File System Access") {
                        Text("AppPlanter reads your working directories and writes log files to ~/.appplanter/logs/. No data is sent to any external server, apart from the update check against the GitHub Releases API (when the About window opens, and once a day unless turned off in Settings > General).")
                    }

                    TermsSection(title: "System File Changes") {
                        Text("If you turn on hosts entries, AppPlanter installs a helper that runs with administrator rights and changes /etc/hosts. It only edits AppPlanter's own marked section; lines outside it are never changed. You can remove the entries with Turn All Off and the helper with Uninstall Helper.")
                        Text("If you turn on HTTPS, AppPlanter creates a local certificate authority, keeps its key in your login keychain, and asks macOS to trust it for your user account. It can only sign local names and the domains you register. You can remove it in Settings > General.")
                    }

                    TermsSection(title: "AI Agents") {
                        Text("If you turn on AI agent access, the coding agents you connect can read your registered apps, their status, URLs, ports, and local domains, and — if you also allow it — your apps' logs. If you allow it as well, they can start, stop, and open your registered apps and turn existing hosts items on or off, and ask you to register projects, add development domains, or stop processes — each request is shown to you in AppPlanter first. You can also have AppPlanter stop the apps an agent started when its connection ends. What they read is sent to the company that runs each agent, under its own terms. All of these settings are off until you turn them on.")
                    }

                    TermsSection(title: "License") {
                        Text("AppPlanter's source code is open-source software released under the MIT License. You may use, copy, modify, and distribute it under the terms of that license. The AppPlanter name and icon and the elephantnode name and logo are not covered by it: a modified version must use a different name and icon and must not use the elephantnode logo.")
                    }

                    TermsSection(title: "Changes") {
                        Text("Features may change or be removed in future versions.")
                    }

                    TermsSection(title: "No Warranty") {
                        Text("AppPlanter is provided \"as is\" without warranty of any kind. The developers are not liable for any damage, data loss, or system issues arising from its use.")
                    }

                    TermsSection(title: "Updates") {
                        Text("These terms may be updated with new versions of the app. Continued use after an update constitutes acceptance of the revised terms.")
                    }
                }
                .padding(20)
            }
            .frame(height: 280)
            .background(Color(NSColor.textBackgroundColor))

            Divider()

            // Buttons
            HStack(spacing: 12) {
                Button("Decline") { onDecline() }
                .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                Button("Accept and Continue") { onAccept() }
                .keyboardShortcut(.return, modifiers: [])
                .buttonStyle(.borderedProminent)
            }
            .padding(20)
        }
        .frame(width: 480)
    }

}

// MARK: - Section

private struct TermsSection<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline)
                .fontWeight(.semibold)
            content()
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#if DEBUG
#Preview {
    TermsPresentation(onDecline: {}, onAccept: {})
}
#endif
