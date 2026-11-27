import SwiftUI

/// 設定 > 一般 の言語の欄。
struct LanguageSettingsSection: View {
    @EnvironmentObject var languageStore: AppLanguageStore
    @EnvironmentObject var processManager: ProcessManager
    @State private var isConfirmingRelaunch = false
    @State private var errorMessage: String?

    var body: some View {
        LanguageSettingsForm(
            selection: Binding(get: { languageStore.selection }, set: { languageStore.select($0) }),
            needsRelaunch: languageStore.needsRelaunch, errorMessage: errorMessage,
            onRelaunch: { if processManager.runningAppNames().isEmpty { relaunch() } else { isConfirmingRelaunch = true } }
        )
        .onAppear { languageStore.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            languageStore.refresh()
        }
        .confirmationDialog("Relaunch AppPlanter?", isPresented: $isConfirmingRelaunch, titleVisibility: .visible) {
            Button("Relaunch", role: .destructive) { relaunch() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Running apps will be stopped: \(processManager.runningAppNames().joined(separator: ", "))")
        }
    }

    private func relaunch() {
        do {
            try AppRelauncher.relaunch()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct LanguageSettingsForm: View {
    @Binding var selection: AppLanguage
    let needsRelaunch: Bool
    var errorMessage: String?
    let onRelaunch: () -> Void

    var body: some View {
        Section {
            Picker("Language", selection: $selection) {
                Text("System Default").tag(AppLanguage.system)
                // 読めない言語の画面からでも選べるよう、それぞれの言語の名前で出す。
                Text(verbatim: "English").tag(AppLanguage.english)
                Text(verbatim: "日本語").tag(AppLanguage.japanese)
            }
            // 設定画面の tint はトグルの塗り用で、選んだ値の文字には暗すぎる。
            .tint(Theme.ink)
            if needsRelaunch {
                HStack {
                    Text("The language changes after you relaunch AppPlanter.")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.mute)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Relaunch") { onRelaunch() }
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.danger)
            }
        }
    }
}
