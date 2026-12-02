import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LogsTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var style: Theme.Style { .application(for: colorScheme) }
    @EnvironmentObject var processManager: ProcessManager
    /// ログはここから読む。`ProcessManager` には実行状態だけがあり、ログが流れても描き直されない。
    @EnvironmentObject var logs: LogStore
    @EnvironmentObject var appStore: AppRegistryStore

    /// 選んでいるアプリのログ（最大 200 KB）。辞書を引くだけで、文字列は複製しない。
    private var logText: String { logs.text(for: processManager.selectedLogAppID) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Space.md) {
                    appPicker
                    Spacer(minLength: Theme.Space.md)
                    logActions
                }
                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    appPicker
                    HStack { Spacer(minLength: 0); logActions }
                }
            }

            if let detectedURL = processManager.selectedDetectedURL() {
                Label("Detected URL: \(detectedURL)", systemImage: "link")
                    .font(Theme.Typography.code)
                    .foregroundStyle(Theme.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(detectedURL)
                    .textSelection(.enabled)
            }

            LogTextView(text: logText, appID: processManager.selectedLogAppID)
                // ログはライト・ダークどちらでも暗い面に明るい文字で出す。
                .background(Theme.console, in: RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if logText.isEmpty {
                        Label(processManager.selectedLogAppID == nil
                              ? "Select an app to view its logs"
                              : "Run logs for the selected app will appear here", systemImage: "text.alignleft")
                            .font(Theme.Typography.code)
                            .foregroundStyle(Theme.consoleText)
                            .padding(Theme.Space.lg)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous)
                        .stroke(style.border(increasedContrast: contrast == .increased), lineWidth: contrast == .increased ? 1 : 0.5)
                )

            logFileFooter
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var appPicker: some View {
        Picker("— Select App —", selection: $processManager.selectedLogAppID) {
            Text("— Select App —").tag(Optional<UUID>.none)
            ForEach(appStore.apps) { app in
                Text(app.name).tag(Optional(app.id))
            }
        }
        .labelsHidden()
        .frame(maxWidth: 320)
        .help(appStore.apps.first { $0.id == processManager.selectedLogAppID }?.name ?? String(localized: "— Select App —"))
    }

    private var logActions: some View {
        HStack(spacing: Theme.Space.sm) {
            Button {
                let log = logText
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(log, forType: .string)
            } label: {
                Label("Copy to clipboard", systemImage: "doc.on.doc")
            }
            .buttonStyle(SecondaryPillButtonStyle())

            Button { copyForAI() } label: {
                Label("Copy for AI", systemImage: "sparkles")
            }
            .buttonStyle(SecondaryPillButtonStyle())
            .help("Copy the last \(LogExport.copyLines) lines with the app's name, folder, command, status, and URL, ready to paste into an AI chat.")

            Button { exportLog() } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(SecondaryPillButtonStyle())

            Button(role: .destructive) { processManager.clearSelectedLog() } label: {
                Label("Clear Log", systemImage: "trash")
            }
            .buttonStyle(SecondaryPillButtonStyle(tint: Theme.danger))
        }
        .fixedSize()
        .disabled(logText.isEmpty)
    }

    private var selectedApp: DevApp? {
        appStore.apps.first { $0.id == processManager.selectedLogAppID }
    }

    /// 書き出しの見出し。何のアプリの、いつの実行の、どんな状態のログかを添える。
    private func exportHeader(for app: DevApp) -> LogExport.Header {
        LogExport.Header(
            appName: app.name, workingDirectory: app.workingDirectory, command: app.shellCommand,
            startedAt: processManager.runStartDate(for: app),
            status: LogExport.statusDescription(ProcessRunOutcome.status(
                isRunning: processManager.isRunning(app: app), last: processManager.lastOutcomeByAppID[app.id])),
            url: processManager.resolvedURL(for: app),
            logFile: processManager.logFileURL(for: app)?.path,
            exportedAt: Date()
        )
    }

    /// 見出し付きで、末尾の行をクリップボードに入れる。AI のチャットにそのまま貼れる形。
    private func copyForAI() {
        guard let app = selectedApp else { return }
        let tail = LogExport.lastLines(logText, count: LogExport.copyLines)
        let document = LogExport.document(header: exportHeader(for: app), logText: tail.text, truncated: tail.truncated)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(document, forType: .string)
    }

    /// 見出し付きで、ログファイルの末尾（最大 2 MB）を、利用者が選んだ場所に書く。
    private func exportLog() {
        guard let app = selectedApp else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = LogExport.fileName(appName: app.name, date: Date())
        panel.allowedContentTypes = [.log, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var text = logText
        var truncated = false
        if let file = processManager.logFileURL(for: app), let tail = try? LogExport.readTail(fileURL: file) {
            (text, truncated) = tail
        }
        let document = LogExport.document(header: exportHeader(for: app), logText: text, truncated: truncated)
        do {
            try Data(document.utf8).write(to: url, options: .atomic)
            // ログには秘密情報が出ることがあるので、持ち主だけが読めるようにしておく。
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            processManager.launchAlert = AppLaunchAlertInfo(title: String(localized: "Could not export the log"),
                                                            message: error.localizedDescription)
        }
    }

    @ViewBuilder
    private var logFileFooter: some View {
        if let id = processManager.selectedLogAppID,
           let app = appStore.apps.first(where: { $0.id == id }),
           let fileURL = processManager.logFileURL(for: app) {
            HStack(spacing: Theme.Space.sm) {
                Image(systemName: "doc.text").foregroundStyle(Theme.mute).accessibilityHidden(true)
                Text(fileURL.path)
                    .font(Theme.Typography.code)
                    .foregroundStyle(Theme.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(fileURL.path)
                    .textSelection(.enabled)
                Spacer(minLength: Theme.Space.sm)
                Button("Show in Finder") {
                    processManager.revealLogFileInFinder(for: app)
                }
                .buttonStyle(SecondaryPillButtonStyle())
                .fixedSize()
            }
            .padding(.top, Theme.Space.xs)
        }
    }
}
