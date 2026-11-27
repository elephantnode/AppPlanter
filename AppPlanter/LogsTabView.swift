import SwiftUI
import AppKit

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

            ScrollViewReader { proxy in
                ScrollView {
                    Text(logText)
                        .font(Theme.Typography.code)
                        .lineSpacing(2)
                        .foregroundStyle(Theme.consoleText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(Theme.Space.md)
                        .id("logBottom")
                }
                // ログはライト・ダークどちらでも暗い面に明るい文字で出す。
                .background(Theme.console, in: RoundedRectangle(cornerRadius: style.cardRadius, style: .continuous))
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
                // 200 KB の文字列同士を比べず、反映の番号で判定する。
                .onChange(of: logs.revision) {
                    proxy.scrollTo("logBottom", anchor: .bottom)
                }
                .onChange(of: processManager.selectedLogAppID) {
                    proxy.scrollTo("logBottom", anchor: .bottom)
                }
            }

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

            Button(role: .destructive) { processManager.clearSelectedLog() } label: {
                Label("Clear Log", systemImage: "trash")
            }
            .buttonStyle(SecondaryPillButtonStyle(tint: Theme.danger))
        }
        .fixedSize()
        .disabled(logText.isEmpty)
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
